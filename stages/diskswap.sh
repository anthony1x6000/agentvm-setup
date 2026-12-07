#!/usr/bin/env bash
# Small disk swapfile as overflow BEHIND zram: zram (priority 180) fills first, the disk is only touched after.
# Run after zram.sh (which removes all disk swap): the gaming master orders them that way.
# Env: SWAP_SIZE (default 2G), SWAP_PRIO (default 10; must stay below zram's 180), SWAP_FILE (default /swapfile)
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
SWAP_SIZE="${SWAP_SIZE:-2G}"; SWAP_PRIO="${SWAP_PRIO:-10}"; SWAP_FILE="${SWAP_FILE:-/swapfile}"
(( SWAP_PRIO < 180 )) || { echo "SWAP_PRIO must be lower than zram's 180 (got $SWAP_PRIO)"; exit 1; }

log "disk swap $SWAP_SIZE at $SWAP_FILE (priority $SWAP_PRIO, below zram 180)"
bytes=$(numfmt --from=iec "$SWAP_SIZE")
if swapon --noheadings --show=NAME,SIZE --bytes | awk -v f="$SWAP_FILE" -v b="$bytes" '$1==f && $2>=b-4096 {ok=1} END{exit !ok}'; then
  echo "already active"
else
  swapoff "$SWAP_FILE" 2>/dev/null || true; rm -f "$SWAP_FILE"
  if [[ "$(findmnt -no FSTYPE -T "$(dirname "$SWAP_FILE")")" == btrfs ]]; then
    # btrfs swapfiles must be NOCOW and uncompressed: mkswapfile does that (a plain dd file fails on swapon)
    btrfs filesystem mkswapfile --size "$SWAP_SIZE" "$SWAP_FILE"
  else
    fallocate -l "$SWAP_SIZE" "$SWAP_FILE" 2>/dev/null || dd if=/dev/zero of="$SWAP_FILE" bs=1M count=$((bytes/1048576)) status=none
    chmod 600 "$SWAP_FILE"; mkswap -q "$SWAP_FILE"
  fi
fi
chmod 600 "$SWAP_FILE"
# fstab: exactly one line for this file, with an explicit priority
sed -i -E "\|^[[:space:]]*$SWAP_FILE[[:space:]]+none[[:space:]]+swap|d" /etc/fstab
echo "$SWAP_FILE none swap defaults,pri=$SWAP_PRIO 0 0" >> /etc/fstab
swapoff "$SWAP_FILE" 2>/dev/null || true
swapon -p "$SWAP_PRIO" "$SWAP_FILE"
swapon --show
