#!/usr/bin/env bash
# Brave browser from Flathub.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
log "Brave (flatpak)"
flatpak install --or-update --system -y --noninteractive flathub com.brave.Browser
