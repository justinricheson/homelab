#!/usr/bin/env bash

# Save a k0s state backup, then apply the version pinned in k0sctl.yaml.
set -euo pipefail
umask 077

DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG="$DIR/../k0sctl.yaml"
BACKUP="$DIR/../k0s_backup_$(date +%Y%m%d-%H%M%S).tar.gz"

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  echo "Usage: $0"
  exit 0
fi
[[ "$#" -eq 0 ]] || { echo "ERROR: Unexpected arguments." >&2; exit 1; }
command -v k0sctl >/dev/null || { echo "ERROR: k0sctl is required." >&2; exit 1; }
[[ -f "$CONFIG" ]] || { echo "ERROR: Missing $CONFIG" >&2; exit 1; }
[[ ! -e "$BACKUP" ]] || { echo "ERROR: Backup path already exists: $BACKUP" >&2; exit 1; }

echo "Backing up the cluster to $BACKUP"
k0sctl backup --config "$CONFIG" --output "$BACKUP"
echo "Applying $CONFIG"
k0sctl apply --config "$CONFIG"
