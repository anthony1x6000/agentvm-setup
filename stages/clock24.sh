#!/usr/bin/env bash
# 24-hour clock everywhere: system locale for time formats + Plasma's own Formats setting.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
LOC="${TIME_LOCALE:-en_GB.UTF-8}"   # English, 24h time, Mon-first weeks, dd/mm/yyyy dates

log "24-hour clock ($LOC for time formats)"
grep -qE "^# *${LOC} " /etc/locale.gen 2>/dev/null && sed -i -E "s/^# *(${LOC} .*)/\1/" /etc/locale.gen
locale -a | grep -qiE "^${LOC/UTF-8/utf-?8}$" || locale-gen "$LOC"
update-locale LC_TIME="$LOC"
# Plasma reads LC_TIME from its own per-user file, which overrides the system locale
runuser -u "$TARGET_USER" -- kwriteconfig6 --file plasma-localerc --group Formats --key LC_TIME "$LOC"
runuser -u "$TARGET_USER" -- kwriteconfig6 --file kdeglobals --group Locale --key LC_TIME "$LOC" || true
