#!/usr/bin/env bash
# DeepSeek Harness (https://github.com/deepseek-ai/deepseek-harness): install `dsh` globally with pnpm and
# run `dsh web` as a systemd *user* service (lingering, so it starts at boot).
#
# Why the npm package and not `pnpm add -g <git url>`: the repo root is a private pnpm *workspace*
# (workspace: deps, no bin), so a git install produces no `dsh`. `@deepseek-ai/dsh` is the same code, published.
#
# Env: TARGET_USER, DSH_TAG (npm dist-tag, default latest),
#      DSH_HOST (bind address, default 127.0.0.1), DSH_PORT (default 3080),
#      DSH_PLUGINS_DIR (clone target, default ~/Projects/dsh-plugins; "" = no clones),
#      DSH_PLUGINS (space-separated plugin specs for the web profile; default below; "" = none)
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
# `latest` (0.2.2-rc.5), not `alpha`: dsh 0.2.3-alpha.4 removed connection.authenticatedUrl, which dsh-remote
# calls, so on alpha.4 the plugin loads but cannot announce any tailnet URL.
DSH_TAG="${DSH_TAG:-latest}"
DSH_HOST="${DSH_HOST:-127.0.0.1}"
DSH_PORT="${DSH_PORT:-3080}"
# anthony1x6000's plugins. Installed into the web profile:
DEFAULT_PLUGINS="dsh-remote dsh-voice-parakeet dsh-autocompact dsh-claude-driver dsh-plugin-opencode-go-usage
 dsh-searxng-search dsh-continue dsh-cu"
# Cloned to ~/Projects/dsh-plugins but NOT installed, because installing them breaks `dsh web` (found by testing):
#  - dsh-notion-connector and dsh-podman-sb declare @deepseek-ai/dsh-tools, dsh-llm, cordis... as hard dependencies,
#    so the profile gets a second, older copy (0.2.1-rc.2) and startup dies with "2 required plugins did not activate
#    (agent-loop, tool-executor-native: missing service `tools`)". They should declare them as peerDependencies.
# Not used at all: the Roblox repos (dsh-rbx, dsh-roblox-skills): never installed or cloned.
CLONE_ONLY="dsh-notion-connector dsh-podman-sb dsh-learn"
if [[ -z ${DSH_PLUGINS+x} ]]; then
  DSH_PLUGINS=""; for n in $DEFAULT_PLUGINS; do DSH_PLUGINS+="github:anthony1x6000/$n#main "; done
fi
DIR="$(cd "$(dirname "$0")" && pwd)"
PNPM_HOME="$TARGET_HOME/.local/share/pnpm"
cd "$TARGET_HOME"   # runuser keeps the caller's cwd, which the target user may not be able to write to

log "DeepSeek Harness: system packages it shells out to"
# bubblewrap = Linux sandbox for the agent's commands (workspace-write mode); git = workspace/diff tooling;
# ripgrep is bundled by npm (@vscode/ripgrep), the system one is a fallback.
"${APT[@]}" install bubblewrap git ripgrep ca-certificates curl
if [[ -n $DSH_PLUGINS ]]; then
  # plugin needs: podman (+rootless helpers) = dsh-searxng-search, dsh-podman-sb;
  # python3-gi/atspi/dbus/pil, libei1, spectacle = dsh-cu (Plasma 6 computer use); flatpak = dsh-cu's flatpak tools
  "${APT[@]}" install podman uidmap passt python3 python3-gi gir1.2-atspi-2.0 python3-dbus python3-pil libei1 flatpak
  # Spectacle is `kde-spectacle` on Ubuntu (the plain name exists on other distros)
  "${APT[@]}" install kde-spectacle || "${APT[@]}" install spectacle || echo "WARNING: no spectacle package; dsh-cu falls back to other screenshot backends"
fi

# Ubuntu 24.04+ can block unprivileged user namespaces, which bwrap needs
if [[ "$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2>/dev/null || echo 0)" == 1 ]]; then
  echo 'kernel.apparmor_restrict_unprivileged_userns = 0' > /etc/sysctl.d/60-bwrap-userns.conf
  sysctl -q -p /etc/sysctl.d/60-bwrap-userns.conf
fi

log "Node.js + pnpm for $TARGET_USER (dsh needs Node >= 24)"
runuser -u "$TARGET_USER" -- bash "$DIR/node.sh"

if [[ $DSH_PLUGINS == *dsh-voice-parakeet* ]] && ! runuser -u "$TARGET_USER" -- test -x "$TARGET_HOME/.local/bin/uv"; then
  log "uv (dsh-voice-parakeet sets up its Python speech engine with it)"
  runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" sh -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'
fi

log "pnpm add -g @deepseek-ai/dsh@$DSH_TAG"
# --config.node-linker=hoisted: upstream packages (dsh-web, dsh-file-reference, ...) import `zod` without
# declaring it, so with pnpm's default isolated layout `dsh web` starts but fails to activate ("Cannot find
# package 'zod'"). A flat node_modules lets it resolve.
# --allow-build: pnpm blocks install scripts by default; these four compile/fetch native parts (node-pty =
# terminal, koffi = FFI, protobufjs, dsh-subprocess-local = process runner). Without them the web UI has no
# working shell/terminal tools.
runuser -u "$TARGET_USER" -- env PNPM_HOME="$PNPM_HOME" PATH="$PNPM_HOME/bin:$PNPM_HOME:$PATH" \
  pnpm add -g "@deepseek-ai/dsh@$DSH_TAG" --config.node-linker=hoisted \
    --allow-build=@deepseek-ai/dsh-subprocess-local --allow-build=koffi \
    --allow-build=node-pty --allow-build=protobufjs
DSH_BIN="$PNPM_HOME/bin/dsh"
[[ -x $DSH_BIN ]] || DSH_BIN="$PNPM_HOME/dsh"
[[ -x $DSH_BIN ]] || { echo "dsh binary not found after install"; exit 1; }
runuser -u "$TARGET_USER" -- env PATH="$PNPM_HOME/bin:$PNPM_HOME:$PATH" "$DSH_BIN" --version

if [[ -n $DSH_PLUGINS ]]; then
  log "DSH plugins into the web profile"
  dshrun() { runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" PNPM_HOME="$PNPM_HOME" PATH="$PNPM_HOME/bin:$PNPM_HOME:$TARGET_HOME/.local/bin:$PATH" "$DSH_BIN" "$@"; }
  failed=()
  for spec in $DSH_PLUGINS; do
    name="${spec##*/}"; name="${name%%#*}"
    echo "--- $name"
    # bundle installs take effect on the next start of dsh web (the service is restarted below).
    # `add` reuses an already-pinned commit, so follow with `update` to move a re-run to the branch head.
    if dshrun plugin --profile web add "$spec"; then dshrun plugin --profile web update "$name" || true
    else failed+=("$name"); fi
  done
  (( ${#failed[@]} == 0 )) || echo "WARNING: failed to install: ${failed[*]}"
  for spec in $DSH_PLUGINS; do
    name="${spec##*/}"; name="${name%%#*}"
    [[ " ${failed[*]-} " == *" $name "* ]] || dshrun --profile web --dump-config | grep -q "$name" \
      || echo "WARNING: $name installed but absent from the composed web profile"
  done
  # let the service user fetch the tailnet's trusted HTTPS cert (`tailscale cert`), else browsers see a self-signed warning
  if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then tailscale set --operator="$TARGET_USER" || true; fi
  command -v tailscale >/dev/null || echo "NOTE: tailscale is not installed here. dsh-remote only announces tailnet URLs once Tailscale is up (install it, then: systemctl --user restart dsh-web, as that user)."
fi

# working copies of the author's repos (failures are only warnings)
DSH_PLUGINS_DIR="${DSH_PLUGINS_DIR-$TARGET_HOME/Projects/dsh-plugins}"
if [[ -n $DSH_PLUGINS_DIR ]]; then
  log "cloning plugin repos into $DSH_PLUGINS_DIR"
  runuser -u "$TARGET_USER" -- mkdir -p "$DSH_PLUGINS_DIR"
  for n in $DEFAULT_PLUGINS $CLONE_ONLY; do
    if [[ -d $DSH_PLUGINS_DIR/$n/.git ]]; then
      runuser -u "$TARGET_USER" -- git -C "$DSH_PLUGINS_DIR/$n" pull --ff-only -q || echo "WARNING: could not update $n"
    else
      runuser -u "$TARGET_USER" -- env GIT_TERMINAL_PROMPT=0 git clone -q "https://github.com/anthony1x6000/$n.git" "$DSH_PLUGINS_DIR/$n" \
        || echo "WARNING: could not clone $n"
    fi
  done
fi

log "systemd USER service dsh-web (profile: web, ${DSH_HOST}:${DSH_PORT})"
# A user unit (~/.config/systemd/user), not a system one: dsh runs as the user with the user's own session
# environment. enable-linger starts the user manager at boot, so it comes up without anyone logging in.
TARGET_UID="$(id -u "$TARGET_USER")"
UNIT_DIR="$TARGET_HOME/.config/systemd/user"
# migrate: an earlier version installed a *system* unit
if [[ -f /etc/systemd/system/dsh-web.service ]]; then
  systemctl disable --now dsh-web.service 2>/dev/null || true
  rm -f /etc/systemd/system/dsh-web.service; systemctl daemon-reload
fi
install -d -o "$TARGET_USER" -g "$(id -gn "$TARGET_USER")" "$TARGET_HOME/.config" "$TARGET_HOME/.config/systemd" "$UNIT_DIR"
cat > "$UNIT_DIR/dsh-web.service" <<EOF2
[Unit]
Description=DeepSeek Harness (dsh web profile)
After=network-online.target

[Service]
Type=simple
WorkingDirectory=$TARGET_HOME
Environment=PNPM_HOME=$PNPM_HOME
Environment=PATH=$PNPM_HOME/bin:$PNPM_HOME:$TARGET_HOME/.local/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=$DSH_BIN web --no-open --host $DSH_HOST --port $DSH_PORT
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF2
chown "$TARGET_USER:$(id -gn "$TARGET_USER")" "$UNIT_DIR/dsh-web.service"
loginctl enable-linger "$TARGET_USER"
systemctl start "user@$TARGET_UID.service"          # make sure the user manager is up right now
for _ in $(seq 1 20); do [[ -S /run/user/$TARGET_UID/bus ]] && break; sleep 1; done
usr() { runuser -u "$TARGET_USER" -- env XDG_RUNTIME_DIR="/run/user/$TARGET_UID" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TARGET_UID/bus" "$@"; }
usr systemctl --user daemon-reload
usr systemctl --user enable dsh-web.service
usr systemctl --user restart dsh-web.service

# prove it really serves (an active unit is not enough: a missing module leaves it "running" but broken)
for _ in $(seq 1 40); do
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://$DSH_HOST:$DSH_PORT/" || true)"
  [[ $code == 401 || $code == 200 || $code == 30? ]] && break; sleep 1
done
dshlog() { journalctl "_UID=$TARGET_UID" "_SYSTEMD_USER_UNIT=dsh-web.service" --no-pager -n "${1:-60}"; }
dshlog 60 | grep -qiE "did not activate|ERR_MODULE_NOT_FOUND" \
  && { echo "ABORT: dsh web started but a plugin failed to activate:"; dshlog 20; exit 1; }
[[ $code == 401 || $code == 200 || $code == 30? ]] || { echo "ABORT: dsh web not answering (HTTP $code)"; exit 1; }
if [[ $DSH_PLUGINS == *dsh-remote* ]]; then
  dshlog 80 | grep -i "dsh-remote" | sed -E 's/token=[A-Za-z0-9_-]+/token=.../' | tail -3 | cut -c1-160 || true
fi
echo "dsh web is up (HTTP $code without token, as expected). It is a user service of $TARGET_USER:"
echo "  systemctl --user status dsh-web      (as $TARGET_USER)"
echo "  Login URL (token changes every start):  journalctl --user -u dsh-web | grep token="
[[ $DSH_HOST == 127.0.0.1 ]] && echo "Remote access: ssh -L $DSH_PORT:localhost:$DSH_PORT <host>, then open the URL above."
exit 0
