#!/usr/bin/env bash
# Bottles (Wine prefix manager) from Flathub.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
log "Bottles (flatpak)"
flatpak install --system -y --noninteractive flathub com.usebottles.bottles
