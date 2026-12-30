#!/bin/bash
# Read-only, explicitly invoked native measurement. No launch, restart, kill, or permissions.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "macOS only" >&2; exit 2; }
pid="${1:?usage: profile.sh PID [seconds]}"
seconds="${2:-60}"
[[ "$pid" =~ ^[0-9]+$ && "$seconds" =~ ^[0-9]+$ && "$seconds" -ge 10 && "$seconds" -le 300 ]] || exit 2
start_identity="$(ps -p "$pid" -o lstart= -o comm=)"
[[ -n "$start_identity" ]] || exit 2
printf 'timestamp_utc,cpu_pct,rss_kib\n'
for ((i=0;i<seconds;i++)); do
  [[ "$(ps -p "$pid" -o lstart= -o comm=)" == "$start_identity" ]] || { echo 'Process stopped or identity changed' >&2;exit 3; }
  read -r cpu rss <<< "$(ps -p "$pid" -o %cpu= -o rss=)"
  printf '%s,%s,%s\n' "$(date -u +%FT%TZ)" "$cpu" "$rss"
  sleep 1
done
# At the caller's discretion, independently record actual physical footprint
# rather than labeling RSS as footprint; permission restrictions may apply:
# vmmap -summary "$pid"
