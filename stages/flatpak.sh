#!/usr/bin/env bash
# Flatpak + the Flathub remote, per user: every flatpak these scripts install is a --user one.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_user
log "flatpak + Flathub"
prepare_apt
apt_root install flatpak
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

# Move system-wide Flathub apps (from earlier versions of these scripts) to the user. App data in ~/.var/app stays.
mapfile -t apps < <(flatpak list --system --app --columns=origin,application | awk '$1=="flathub"{print $2}')
for app in "${apps[@]}"; do
  log "moving $app from system to user"
  flatpak install --user --or-update -y --noninteractive flathub "$app"
  sudo flatpak uninstall --system -y --noninteractive "$app" </dev/null
done
if [[ -n $(flatpak list --system --columns=application) ]]; then
  sudo flatpak uninstall --system --unused -y --noninteractive </dev/null
fi
# With nothing left system-wide, drop that remote too, so `flatpak install` never asks system or user.
if [[ -z $(flatpak list --system --columns=application) ]] && flatpak remotes --system --columns=name | grep -qx flathub; then
  sudo flatpak remote-delete --system flathub </dev/null
fi
