#!/usr/bin/env bash
# gaming-vm-setup.sh — master script for a GPU-passthrough gaming VM. Runs, in order:
#   mirror debloat flatpak nvidia sunshine autologin clock24 zram diskswap bottles finalize
# (Bottles from Flathub; no Brave/Node — use agent-vm-setup.sh for those.)
# Run:  sudo ./gaming-vm-setup.sh         (reboots at the end; NO_REBOOT=1 to skip)
# Skip stages:  SKIP="zram" sudo -E ./gaming-vm-setup.sh
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/common.sh"; require_root
SKIP=" ${SKIP:-} "
stage() { [[ $SKIP == *" $1 "* ]] && { echo "skipping $1"; return; }
          printf '\n\033[1;35m######## %s\033[0m\n' "$1"; bash "$DIR/stages/$1.sh"; }

for s in mirror debloat flatpak nvidia sunshine autologin clock24 zram diskswap bottles finalize; do stage "$s"; done

log "gaming VM setup complete"; remove_video_banner
if [[ -z ${NO_REBOOT:-} ]]; then echo "rebooting in 15s"; sleep 15; systemctl reboot; fi
