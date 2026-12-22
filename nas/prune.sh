#!/usr/bin/env bash

set -euo pipefail

apply=false
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--apply" ) ]]; then
  echo "Usage: $0 [--apply]" >&2
  echo "Default: preview retention and prune actions without changing the repository." >&2
  echo "Apply:   $0 --apply" >&2
  exit 2
fi
if [[ $# -eq 1 ]]; then
  apply=true
fi

KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/sync/docs/misc/personal.kdbx}"
KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"
AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
S3_REPOSITORY="s3:s3.amazonaws.com/nas-backup-790055257995-us-east-1-an/restic"
BACKUP_VOLUME="${BACKUP_VOLUME:-/Volumes/backup}"

for command_name in keepassxc-cli restic; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $command_name" >&2
    exit 1
  fi
done

if [[ ! -f "$KEEPASS_DB" ]]; then
  echo "ERROR: KeePassXC database not found: $KEEPASS_DB" >&2
  exit 1
fi
if [[ ! -t 0 ]]; then
  echo "ERROR: Run this script from an interactive terminal." >&2
  exit 1
fi

read -r -p "Prune (1) S3 or (2) the external drive? [1]: " repository_choice
repository_choice="${repository_choice:-1}"
case "$repository_choice" in
  1)
    repository_name="S3"
    RESTIC_REPOSITORY="$S3_REPOSITORY"
    RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${TMPDIR:-/tmp}/nas-restic-cache}"
    ;;
  2)
    repository_name="external drive"
    RESTIC_REPOSITORY="${EXTERNAL_RESTIC_REPOSITORY:-$BACKUP_VOLUME/restic}"
    RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${TMPDIR:-/tmp}/nas-restic-external-cache}"
    backup_mount_line="$(mount | grep -F " on $BACKUP_VOLUME (" || true)"
    if [[ -z "$backup_mount_line" || "$backup_mount_line" == *"(smbfs,"* ]]; then
      echo "ERROR: External drive backup is not mounted at $BACKUP_VOLUME." >&2
      exit 1
    fi
    ;;
  *)
    echo "ERROR: Choose 1 for S3 or 2 for the external drive." >&2
    exit 1
    ;;
esac

echo "Unlock KeePassXC to read the Restic repository password."
if ! secret_notes="$(keepassxc-cli show --show-protected --attributes Notes \
  "$KEEPASS_DB" "$KEEPASS_ENTRY")"; then
  echo "ERROR: Could not read KeePassXC entry: $KEEPASS_ENTRY" >&2
  exit 1
fi

get_secret() {
  local wanted="$1" line entry key value result="" matches=0
  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ "$line" == "k0s secrets "* ]] || continue
    entry="${line#k0s secrets }"
    [[ "$entry" == *:* ]] || continue
    key="${entry%%:*}"
    value="${entry#*:}"
    [[ "$value" == " "* ]] && value="${value# }"
    if [[ "$key" == "$wanted" ]]; then
      result="$value"
      matches=$((matches + 1))
    fi
  done <<< "$secret_notes"

  if [[ "$matches" -ne 1 ]]; then
    echo "ERROR: Expected exactly one KeePassXC secret named '$wanted'; found $matches." >&2
    return 1
  fi
  printf '%s' "$result"
}

RESTIC_PASSWORD="$(get_secret nas-restic-repository-password)"
if [[ "$repository_choice" == 1 ]]; then
  AWS_ACCESS_KEY_ID="$(get_secret nas-restic-prune-access-key-id)"
  AWS_SECRET_ACCESS_KEY="$(get_secret nas-restic-prune-secret-access-key)"
fi
unset secret_notes
trap 'unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY RESTIC_PASSWORD' EXIT

restic_cmd() {
  if [[ "$repository_choice" == 1 ]]; then
    AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" \
    AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY" \
    AWS_DEFAULT_REGION="$AWS_DEFAULT_REGION" \
    RESTIC_REPOSITORY="$RESTIC_REPOSITORY" \
    RESTIC_PASSWORD="$RESTIC_PASSWORD" \
    RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR" \
      restic "$@"
  else
    RESTIC_REPOSITORY="$RESTIC_REPOSITORY" \
    RESTIC_PASSWORD="$RESTIC_PASSWORD" \
    RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR" \
      restic "$@"
  fi
}

if ! restic_cmd cat config >/dev/null; then
  echo "ERROR: Could not open the Restic repository with the prune credentials." >&2
  exit 1
fi

echo
echo "Repository: $repository_name ($RESTIC_REPOSITORY)"
echo "Retention policy: keep 30 daily, 52 weekly, and 60 monthly snapshots."
echo "DRY RUN: previewing snapshots that would be removed; no repository data will be changed."
restic_cmd forget --group-by paths \
  --keep-daily 30 \
  --keep-weekly 52 \
  --keep-monthly 60 \
  --dry-run

echo
echo "DRY RUN: previewing data that prune would remove; no repository data will be changed."
restic_cmd prune --dry-run

if [[ "$apply" != true ]]; then
  echo
  echo "Dry run complete; the repository was not changed."
  echo "To apply the retention policy and prune unreferenced data, run: $0 --apply"
  exit 0
fi

echo
echo "APPLY MODE: the next commands will remove expired snapshots and prune unreferenced data."
read -r -p "Type PRUNE to continue: " confirmation
if [[ "$confirmation" != "PRUNE" ]]; then
  echo "Prune cancelled; the repository was not changed."
  exit 0
fi

restic_cmd forget --group-by paths \
  --keep-daily 30 \
  --keep-weekly 52 \
  --keep-monthly 60

echo "Pruning unreferenced repository data."
restic_cmd prune
echo "Restic forget and prune completed."
