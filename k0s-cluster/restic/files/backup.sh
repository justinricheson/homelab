#!/bin/sh

set -u

publish_status() {
  status="$1"
  timestamp="$(date -u +%FT%TZ)"
  printf '{"status":"%s","time":"%s"}\n' "$status" "$timestamp" > "/status/$status"
}

publish_status start

restic cat config >/dev/null 2>&1
repo_status=$?
backup_status=0

if [ "$repo_status" -eq 10 ]; then
  echo "Initializing Restic repository"
  restic init || backup_status=$?
elif [ "$repo_status" -ne 0 ]; then
  echo "ERROR: Could not open Restic repository (exit status $repo_status)." >&2
  backup_status="$repo_status"
fi

if [ "$backup_status" -eq 0 ]; then
  restic backup --host nas --exclude "$SOURCE_PATH/#Recycle/**" "$SOURCE_PATH" || backup_status=$?
fi

if [ "$backup_status" -eq 0 ]; then
  publish_status success
else
  publish_status failure
fi

touch /status/done
exit "$backup_status"
