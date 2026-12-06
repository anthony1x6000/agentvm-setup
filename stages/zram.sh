#!/usr/bin/env bash
# install-zram.sh — remove all disk swap, set up zram swap = 50% of RAM, zstd compressed.
# Run:  sudo ./install-zram.sh   (idempotent)
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run as root (sudo)"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

ZRAM_FRACTION="${ZRAM_FRACTION:-50}"   # percent of RAM
log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

log "removing disk swap"
# swap partitions / files that are active
while read -r dev type _; do
  [[ $type == zram* || $dev == /dev/zram* ]] && continue
  swapoff "$dev" 2>/dev/null || true
  [[ -f $dev ]] && rm -f "$dev"
done < <(swapon --noheadings --show=NAME,TYPE 2>/dev/null | awk '{print $1, $2}')
# fstab entries
if grep -qE '^[^#].*[[:space:]]swap[[:space:]]' /etc/fstab; then
  cp -a /etc/fstab "/etc/fstab.bak.$(date +%s)"
  sed -i -E '/^[^#].*[[:space:]]swap[[:space:]]/ s/^/# disabled by install-zram.sh: /' /etc/fstab
fi
# common leftovers (btrfs swapfile subvolume, Ubuntu's default /swap.img, systemd swap units)
rm -f /swapfile /swap.img /swap/swapfile 2>/dev/null || true
systemctl mask swap.target >/dev/null 2>&1 || true   # no on-demand disk swap units
systemctl unmask swap.target >/dev/null 2>&1 || true # (target itself must stay usable for zram)
# resume= would point at the removed swap; hibernation is meaningless on this box
rm -f /etc/initramfs-tools/conf.d/resume
# conflicting zram implementations
apt-get -y purge zram-config zram-tools systemd-zram 2>/dev/null || true

log "installing systemd-zram-generator"
apt-get -y install systemd-zram-generator

cat > /etc/systemd/zram-generator.conf <<EOF
[zram0]
zram-size = ram * ${ZRAM_FRACTION} / 100
compression-algorithm = zstd
swap-priority = 180
fs-type = swap
EOF

# zswap would stack a second compressed cache in front of zram; turn it off
echo 0 > /sys/module/zswap/parameters/enabled 2>/dev/null || true
cat > /etc/sysctl.d/99-zram.conf <<'EOF'
# zram is RAM-speed: prefer swapping anon pages over dropping file cache, and don't read ahead on swap-in
vm.swappiness = 180
vm.page-cluster = 0
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
EOF
sysctl --system >/dev/null

systemctl daemon-reload
systemctl restart systemd-zram-setup@zram0.service
update-initramfs -u -k all >/dev/null

log "result"
swapon --show
zramctl
