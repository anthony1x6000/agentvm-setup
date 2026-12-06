#!/usr/bin/env bash
# install-ssd-tuning.sh — tune a btrfs-on-cheap-SSD box (slow writes, fast reads).
# Strategy: write less (compression, lazy commits, tmpfs scratch, batched journal),
#           read faster (big readahead, no scheduler overhead), trim weekly instead of continuously.
# Run:  sudo ./install-ssd-tuning.sh   (idempotent; takes full effect after reboot)
#   CACHE_TMPFS=1  also put ~USER/.cache on a 2G tmpfs (cache is lost on reboot)
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run as root (sudo)"; exit 1; }

TARGET_USER="${TARGET_USER:-${SUDO_USER:-virt}}"
log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

###############################################################################
log "btrfs mount options: zstd:1 compression, lazy commit, no autodefrag, async discard"
###############################################################################
cp -a /etc/fstab "/etc/fstab.bak.$(date +%s)"
# strip options we manage, then append ours. Existing `subvol=` etc. are untouched.
awk '
  $1 !~ /^#/ && $3 == "btrfs" {
    n = split($4, o, ","); out = ""
    for (i = 1; i <= n; i++) {
      if (o[i] ~ /^(autodefrag|noautodefrag|compress(-force)?(=.*)?|commit=.*|ssd|nossd|noatime|relatime|discard(=.*)?|nodiscard|space_cache(=.*)?|defaults)$/) continue
      out = out (out ? "," : "") o[i]
    }
    $4 = out (out ? "," : "") "noatime,compress=zstd:1,commit=120,ssd,discard=async,space_cache=v2"
  }
  { print }
' /etc/fstab > /etc/fstab.new && mv /etc/fstab.new /etc/fstab
findmnt --verify --tab-file /etc/fstab >/dev/null 2>&1 || echo "WARNING: findmnt --verify reported issues; check /etc/fstab"
# apply live where possible (compress only affects new writes — nothing is rewritten)
mount -o remount,noautodefrag,compress=zstd:1,commit=120,ssd,discard=async / 2>/dev/null || true

###############################################################################
log "TRIM weekly, not continuously"
###############################################################################
systemctl enable --now fstrim.timer

###############################################################################
log "block layer: no scheduler (host already schedules), 8 MiB readahead"
###############################################################################
cat > /etc/udev/rules.d/60-ssd-tuning.rules <<'EOF'
ACTION=="add|change", KERNEL=="vd[a-z]|sd[a-z]|nvme[0-9]n[0-9]", ENV{DEVTYPE}=="disk", ATTR{queue/scheduler}="none", ATTR{queue/read_ahead_kb}="8192", ATTR{queue/rotational}="0"
EOF
udevadm control --reload
udevadm trigger --subsystem-match=block --action=change

###############################################################################
log "VM writeback: batch dirty pages into big, infrequent flushes"
###############################################################################
cat > /etc/sysctl.d/98-ssd-writeback.conf <<'EOF'
vm.dirty_background_ratio = 10
vm.dirty_ratio = 40
vm.dirty_writeback_centisecs = 3000
vm.dirty_expire_centisecs = 12000
vm.vfs_cache_pressure = 50
EOF
sysctl --system >/dev/null

###############################################################################
log "stop writing scratch data to disk"
###############################################################################
if ! findmnt -n /tmp | grep -q tmpfs && ! grep -qE '^tmpfs[[:space:]]+/tmp[[:space:]]' /etc/fstab; then
  echo 'tmpfs /tmp tmpfs defaults,noatime,nosuid,nodev,mode=1777,size=50% 0 0' >> /etc/fstab
fi
if [[ -n ${CACHE_TMPFS:-} ]]; then
  uid=$(id -u "$TARGET_USER"); gid=$(id -g "$TARGET_USER"); home=$(getent passwd "$TARGET_USER" | cut -d: -f6)
  grep -qF "$home/.cache" /etc/fstab || \
    echo "tmpfs $home/.cache tmpfs noatime,nosuid,nodev,mode=0700,uid=$uid,gid=$gid,size=2G 0 0" >> /etc/fstab
fi
# journald: keep logs on disk but flush them every 5 min and cap the size
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/ssd.conf <<'EOF'
[Journal]
SyncIntervalSec=5m
SystemMaxUse=100M
Compress=yes
EOF
# no coredumps written to disk
mkdir -p /etc/systemd/coredump.conf.d
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' > /etc/systemd/coredump.conf.d/none.conf
# no periodic btrfs scrub rewriting/reading the whole disk
systemctl disable --now btrfs-scrub@-.timer 2>/dev/null || true

systemctl daemon-reload
systemctl restart systemd-journald
log "done. Reboot to apply tmpfs mounts and the full mount options."
findmnt -no OPTIONS /
