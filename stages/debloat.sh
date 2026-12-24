#!/usr/bin/env bash
# Debloat: nuke snap, strip Kubuntu to bare essentials, set the default Plasma 6 wallpaper.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root

log "debloat: snap must die"
# Block snap shims from ever coming back (firefox/thunderbird debs are snap installers)
cat > /etc/apt/preferences.d/no-snap.pref <<'EOF2'
Package: snapd firefox thunderbird chromium-browser
Pin: release a=*
Pin-Priority: -10
EOF2

if command -v snap >/dev/null; then
  systemctl start snapd.socket snapd.service 2>/dev/null || true
  # apps first, then themes/runtimes, then bases, then snapd itself; loop until empty
  for _ in 1 2 3 4 5 6; do
    mapfile -t snaps < <(snap list 2>/dev/null | awk 'NR>1{print $1}')
    [[ ${#snaps[@]} -eq 0 ]] && break
    for s in "${snaps[@]}"; do snap remove --purge "$s" 2>/dev/null || true; done
  done
fi
systemctl disable --now snapd.service snapd.socket snapd.seeded.service 2>/dev/null || true
apt-get -y purge snapd plasma-discover-backend-snap 2>/dev/null || true
umount /snap/* 2>/dev/null || true
rm -rf /snap /var/snap /var/lib/snapd /var/cache/snapd /root/snap "$TARGET_HOME/snap"

log "debloat: Kubuntu -> bare essentials"
# Packages we insist on keeping; pin them as manual so purging the metapackage can't autoremove them.
KEEP=(plasma-desktop plasma-workspace kwin-wayland sddm kde-config-sddm sddm-theme-breeze
      konsole dolphin plasma-nm plasma-pa kscreen powerdevil xdg-desktop-portal-kde
      kde-cli-tools kde-style-breeze breeze breeze-icon-theme systemsettings
      network-manager pipewire pipewire-pulse wireplumber openssh-server ssh
      ubuntu-minimal ubuntu-standard linux-generic tailscale
      kubuntu-settings-desktop pipewire-audio)   # Kubuntu theme/panel defaults, and sound
mapfile -t keep_installed < <(filter_installed "${KEEP[@]}")
[[ ${#keep_installed[@]} -gt 0 ]] && apt-mark manual "${keep_installed[@]}" >/dev/null

BLOAT=(kubuntu-desktop firefox thunderbird 'libreoffice*' elisa haruna okular 'okular-*' gwenview 'gwenview-*'
       kate 'kate-*' ark kdeconnect usb-creator-kde usb-creator-common
       plasma-discover 'plasma-discover-*' kde-config-updates kubuntu-notification-helper
       kubuntu-docs plasma-welcome skanlite skanpage khelpcenter partitionmanager ktorrent transmission-qt
       calamares 'calamares-*' libcalamares3.3 kubuntu-driver-manager muon
       whoopsie apport apport-gtk apport-kde ubuntu-report popularity-contest
       'openoffice.org-hyphenation' kde-spectacle)
# expand globs against what's actually installed
mapfile -t bloat_installed < <(dpkg-query -Wf '${db:Status-Status} ${Package}\n' | awk '$1=="installed"{print $2}' | \
  grep -xE "$(printf '%s\n' "${BLOAT[@]}" | sed 's/[.]/\\./g; s/\*/.*/g' | paste -sd'|')" || true)

if [[ ${#bloat_installed[@]} -gt 0 ]]; then
  # Safety net: simulate, and abort if the transaction would remove anything protected.
  PROTECT='^(plasma-desktop|plasma-workspace|kwin-wayland|sddm|konsole|dolphin|network-manager|openssh-server|tailscale|systemsettings|linux-image-.*|linux-generic|ubuntu-minimal)$'
  sim=$(apt-get -s purge --autoremove "${bloat_installed[@]}" | awk '/^Purg /{print $2}')
  if grep -qE "$PROTECT" <<<"$sim"; then
    echo "ABORT: simulated purge would remove protected packages:"; grep -E "$PROTECT" <<<"$sim"; exit 1
  fi
  "${APT[@]}" purge --autoremove "${bloat_installed[@]}"
fi
"${APT[@]}" autoremove --purge
# autoremove sweeps away small tools that only the desktop metapackage pulled in; keep a sane base.
"${APT[@]}" install curl wget git unzip zip jq htop pciutils unattended-upgrades software-properties-common
# Named again so a machine that an earlier version of this stage stripped of them gets them back on a rerun.
"${APT[@]}" install kubuntu-settings-desktop pipewire-audio

log "debloat: default Plasma 6 wallpaper"
WALLPAPER_URL="${WALLPAPER_URL:-https://upload.wikimedia.org/wikipedia/commons/f/fc/A_more_distant_Go_Train_No._559_at_St._Catharines_GO_Station.jpg}"
install -d /usr/share/wallpapers/agentvm
curl -fsSL -L -o /usr/share/wallpapers/agentvm/wallpaper.jpg "$WALLPAPER_URL"
chmod 644 /usr/share/wallpapers/agentvm/wallpaper.jpg
# Plasma only builds its desktop config at first login, so apply the image from a one-shot autostart.
cat > /usr/local/bin/agentvm-apply-wallpaper <<'EOF2'
#!/bin/sh
marker="$HOME/.config/agentvm-wallpaper-applied"
[ -e "$marker" ] && exit 0
for _ in $(seq 1 30); do
  if plasma-apply-wallpaperimage /usr/share/wallpapers/agentvm/wallpaper.jpg >/dev/null 2>&1; then
    touch "$marker"; exit 0
  fi
  sleep 2
done
EOF2
chmod +x /usr/local/bin/agentvm-apply-wallpaper
cat > /etc/xdg/autostart/agentvm-wallpaper.desktop <<'EOF2'
[Desktop Entry]
Type=Application
Name=Apply default wallpaper
Exec=/usr/local/bin/agentvm-apply-wallpaper
OnlyShowIn=KDE;
EOF2
