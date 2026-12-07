#!/usr/bin/env bash
# DeepSeek Harness (https://github.com/deepseek-ai/deepseek-harness): install `dsh` globally with pnpm and
# run `dsh web` as a systemd *user* service (lingering, so it starts at boot).
#
# Why the npm package and not `pnpm add -g <git url>`: the repo root is a private pnpm *workspace*
# (workspace: deps, no bin), so a git install produces no `dsh`. `@deepseek-ai/dsh` is the same code, published.
#
# Env: TARGET_USER, DSH_TAG (npm dist-tag, default latest),
#      DSH_HOST (bind address, default 127.0.0.1), DSH_PORT (default 3080),
#      DSH_REMOTE_SPEC (plugin to add to the web profile, default github:anthony1x6000/dsh-remote#main; "" = skip)
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
# `latest` (0.2.2-rc.5), not `alpha`: dsh 0.2.3-alpha.4 removed connection.authenticatedUrl, which dsh-remote
# calls, so on alpha.4 the plugin loads but cannot announce any tailnet URL.
DSH_TAG="${DSH_TAG:-latest}"
DSH_HOST="${DSH_HOST:-127.0.0.1}"
DSH_PORT="${DSH_PORT:-3080}"
DSH_REMOTE_SPEC="${DSH_REMOTE_SPEC-github:anthony1x6000/dsh-remote#main}"
DIR="$(cd "$(dirname "$0")" && pwd)"
PNPM_HOME="$TARGET_HOME/.local/share/pnpm"
cd "$TARGET_HOME"   # runuser keeps the caller's cwd, which the target user may not be able to write to

log "DeepSeek Harness: system packages it shells out to"
# bubblewrap = Linux sandbox for the agent's commands (workspace-write mode); git = workspace/diff tooling;
# ripgrep is bundled by npm (@vscode/ripgrep), the system one is a fallback.
"${APT[@]}" install bubblewrap git ripgrep ca-certificates curl

# Ubuntu 24.04+ can block unprivileged user namespaces, which bwrap needs
if [[ "$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2>/dev/null || echo 0)" == 1 ]]; then
  echo 'kernel.apparmor_restrict_unprivileged_userns = 0' > /etc/sysctl.d/60-bwrap-userns.conf
  sysctl -q -p /etc/sysctl.d/60-bwrap-userns.conf
fi

log "Node.js + pnpm for $TARGET_USER (dsh needs Node >= 24)"
runuser -u "$TARGET_USER" -- bash "$DIR/node.sh"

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

if [[ -n $DSH_REMOTE_SPEC ]]; then
  log "dsh-remote plugin (serves the GUI over Tailscale) into the web profile"
  # a bundle install: takes effect on the next start of dsh web (the service is restarted below).
  # `add` reuses an already-pinned commit, so follow with `update` to move a re-run to the branch head.
  dshrun() { runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" PNPM_HOME="$PNPM_HOME" PATH="$PNPM_HOME/bin:$PNPM_HOME:$PATH" "$DSH_BIN" "$@"; }
  dshrun plugin --profile web add "$DSH_REMOTE_SPEC"
  dshrun plugin --profile web update dsh-remote || true
  dshrun --profile web --dump-config | grep -q "dsh-remote" || { echo "ABORT: dsh-remote is not in the web profile after install"; exit 1; }
  # let the service user fetch the tailnet's trusted HTTPS cert (`tailscale cert`), else browsers see a self-signed warning
  if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then tailscale set --operator="$TARGET_USER" || true; fi
  command -v tailscale >/dev/null || echo "NOTE: tailscale is not installed here. dsh-remote only announces tailnet URLs once Tailscale is up (install it, then: systemctl --user restart dsh-web, as that user)."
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
Environment=PATH=$PNPM_HOME/bin:$PNPM_HOME:/usr/local/bin:/usr/bin:/bin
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
if [[ -n $DSH_REMOTE_SPEC ]]; then
  dshlog 80 | grep -i "dsh-remote" | sed -E 's/token=[A-Za-z0-9_-]+/token=.../' | tail -3 | cut -c1-160 || true
fi
echo "dsh web is up (HTTP $code without token, as expected). It is a user service of $TARGET_USER:"
echo "  systemctl --user status dsh-web      (as $TARGET_USER)"
echo "  Login URL (token changes every start):  journalctl --user -u dsh-web | grep token="
[[ $DSH_HOST == 127.0.0.1 ]] && echo "Remote access: ssh -L $DSH_PORT:localhost:$DSH_PORT <host>, then open the URL above."
exit 0
