#!/usr/bin/env bash
# Flatpak + the Flathub remote (system-wide).
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
log "flatpak + Flathub"
"${APT[@]}" install flatpak
flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
