#!/usr/bin/env bash
# Rebuild initramfs and grub after modprobe/cmdline changes. Does not reboot.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
log "finalising: initramfs + grub"
update-initramfs -u -k all
update-grub
