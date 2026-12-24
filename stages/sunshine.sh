#!/usr/bin/env bash
# Sunshine game-stream host, as a systemd user service of the user running this.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_user
SUNSHINE_VER_URL="https://api.github.com/repos/LizardByte/Sunshine/releases/latest"

log "Sunshine (user service)"
. /etc/os-release
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# fetch to a file first: `curl | grep | head -1` dies of SIGPIPE under pipefail
curl -fsSL -L -o "$tmp/release.json" "$SUNSHINE_VER_URL"
deb_url="$(grep -oE "https://[^\"]+ubuntu${VERSION_ID}_amd64\.deb" "$tmp/release.json" | sed -n 1p)"
[[ -n $deb_url ]] || { echo "no Sunshine .deb for Ubuntu $VERSION_ID"; exit 1; }
curl -fsSL -L -o "$tmp/sunshine.deb" "$deb_url"
chmod 755 "$tmp"   # apt's sandbox user has to reach the .deb
prepare_apt
apt_root install "$tmp/sunshine.deb"
# The package ships it as app-dev.lizardbyte.app.Sunshine.service (alias sunshine.service appears once enabled)
unit="$(basename "$(ls /usr/lib/systemd/user/*[Ss]unshine*.service | head -n1)")"
# earlier versions enabled it for all users and kept the drop-in under /etc
sudo systemctl --global disable "$unit" 2>/dev/null || true
sudo rm -rf /etc/systemd/user/"$unit".d
# Headless portal capture: on KDE Wayland Sunshine captures through the xdg portal, whose first use opens a
# permission dialog nobody can click on a headless box (Sunshine then never opens its ports). Pre-authorize
# the app on every start via the portal permission store (table kde-authorized, id remote-desktop).
dropin="$HOME/.config/systemd/user/$unit.d"
mkdir -p "$dropin"
cat > "$dropin"/10-portal-permission.conf <<'EOF2'
[Service]
ExecStartPre=-/usr/bin/busctl --user call org.freedesktop.impl.portal.PermissionStore /org/freedesktop/impl/portal/PermissionStore org.freedesktop.impl.portal.PermissionStore SetPermission sbssas kde-authorized true remote-desktop dev.lizardbyte.app.Sunshine 1 yes
# Seen on a first login: Sunshine hangs during startup, "active" but with no port open, until it is restarted.
# Fail the start if it listens on nothing within 60 s, so Restart=on-failure retries it. ($$ is a literal $.)
ExecStartPost=/bin/sh -c 'for i in $$(seq 60); do ss -ltnp | grep -q "pid=${MAINPID}," && exit 0; sleep 1; done; echo "no listening port after 60s, restarting"; exit 1'
EOF2
# Sunshine needs uinput for virtual input devices
echo uinput | sudo tee /etc/modules-load.d/uinput.conf >/dev/null
sudo udevadm control --reload 2>/dev/null || true
systemctl --user daemon-reload
systemctl --user enable "$unit"   # `systemctl --user status sunshine`; starts with the graphical session
# Optional: preseed web-UI credentials:  SUNSHINE_USER=x SUNSHINE_PASS=y ./agent-vm-setup.sh
if [[ -n ${SUNSHINE_USER:-} && -n ${SUNSHINE_PASS:-} ]]; then
  sunshine --creds "$SUNSHINE_USER" "$SUNSHINE_PASS" || true
fi
