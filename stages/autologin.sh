#!/usr/bin/env bash
# SDDM autologin into Plasma (Wayland): no password, no wallet, no screen lock.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root

log "SDDM autologin -> Plasma (Wayland), no passwords, no prompts"
mkdir -p /etc/sddm.conf.d
cat > /etc/sddm.conf.d/99-autologin.conf <<EOF2
[Autologin]
User=${TARGET_USER}
Session=plasma
Relogin=false
EOF2
# autologin never unlocks KWallet -> disable it; no screen lock either (headless streaming box)
kw() { runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" kwriteconfig6 "$@" 2>/dev/null || true; }
if command -v kwriteconfig6 >/dev/null; then
  kw --file kwalletrc --group Wallet --key Enabled false
  kw --file kscreenlockerrc --group Daemon --key Autolock false
  kw --file kscreenlockerrc --group Daemon --key LockOnResume false
  kw --file powerdevilrc --group AC --group SuspendAndShutdown --key AutoSuspendAction 0
fi
systemctl set-default graphical.target
