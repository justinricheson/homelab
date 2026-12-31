#!/bin/sh

# Each device script receives its JSON values, projected secret directory, and
# writable backup directory. It should exit nonzero on failure; this wrapper
# publishes a common completion metric for every device.
set -u

failed=0
while read -r device script; do
  [ -n "${device:-}" ] || continue
  case "$device" in
    *[!A-Za-z0-9_-]*) echo "ERROR: Invalid device name in config: $device" >&2; failed=1; continue ;;
  esac
  case "$script" in
    *[!A-Za-z0-9_.-]*) echo "ERROR: Invalid script name for $device: $script" >&2; failed=1; continue ;;
  esac
  if [ -z "$script" ] || [ ! -f "/scripts/$script" ]; then
    echo "ERROR: Backup script not found for $device: $script" >&2
    failed=1
    continue
  fi

  output_dir="/backups/devices/$device"
  mkdir -p "$output_dir"
  started="$(date +%s)"
  status=success
  if ! python3 "/scripts/$script" \
    "/config/$device.json" \
    "/secrets/$device" \
    "$output_dir"; then
    status=failure
    failed=1
  fi
  ended="$(date +%s)"
  duration=$((ended - started))
  metrics="$(python3 -c '
import pathlib, stat, sys

file_count = 0
byte_count = 0
for path in pathlib.Path(sys.argv[1]).rglob("*"):
    try:
        info = path.stat()
    except OSError:
        continue
    if stat.S_ISREG(info.st_mode):
        file_count += 1
        byte_count += info.st_size
print(file_count, byte_count)
' "$output_dir")"
  set -- $metrics
  file_count="${1:-0}"
  byte_count="${2:-0}"
  timestamp="$(date -u +%FT%TZ)"
  event_tmp="/status/.$device.json"
  printf '{"device":"%s","status":"%s","time":"%s","duration_seconds":%s,"backup_files":%s,"backup_bytes":%s}\n' \
    "$device" "$status" "$timestamp" "$duration" "$file_count" "$byte_count" \
    > "$event_tmp"
  mv -f "$event_tmp" "/status/$device.json"
done < /config/devices.tsv

touch /status/done
exit "$failed"
