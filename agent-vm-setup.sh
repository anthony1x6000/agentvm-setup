#!/usr/bin/env bash
# agent-vm-setup.sh — master script for the Sunshine/Plasma agent VM. Runs, in order:
#   mirror debloat flatpak brave nvidia sunshine autologin zram ssd-tuning node finalize
# Run:  ./agent-vm-setup.sh          (reboots at the end; NO_REBOOT=1 to skip)
# Skip stages:  SKIP="node ssd-tuning" ./agent-vm-setup.sh
# Any single stage can also be run alone:  sudo ./stages/zram.sh
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/common.sh"; require_user
SKIP=" ${SKIP:-} "
keep_sudo
stage() { [[ $SKIP == *" $1 "* ]] && { echo "skipping $1"; return; }
          printf '\n\033[1;35m######## %s\033[0m\n' "$1"; run_stage "$1"; }

for s in mirror debloat flatpak brave nvidia sunshine autologin clock24 zram ssd-tuning node finalize; do stage "$s"; done

log "agent VM setup complete"; remove_video_banner
if [[ -z ${NO_REBOOT:-} ]]; then echo "rebooting in 15s"; sleep 15; sudo systemctl reboot; fi
