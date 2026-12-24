#!/usr/bin/env bash
# Brave browser from Flathub.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_user
log "Brave (flatpak)"
flatpak install --or-update --user -y --noninteractive flathub com.brave.Browser
