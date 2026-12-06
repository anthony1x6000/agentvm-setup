#!/usr/bin/env bash
# Point apt at the University of Waterloo CSC mirror (archive + security).
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
MIRROR="${MIRROR:-https://mirror.csclub.uwaterloo.ca/ubuntu}"
log "apt mirror -> $MIRROR"
for f in /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list; do
  [[ -f $f ]] && sed -i -E "s#https?://(archive|security|[a-z]{2}\.archive)\.ubuntu\.com/ubuntu/?#${MIRROR}/#g" "$f"
done
apt-get update
