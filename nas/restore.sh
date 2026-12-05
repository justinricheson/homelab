#!/usr/bin/env bash

set -euo pipefail
umask 077

KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/Documents/misc/personal.kdbx}"
KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"
RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-s3:s3.amazonaws.com/nas-backup-790055257995-us-east-1-an/restic}"
AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${TMPDIR:-/tmp}/nas-restic-cache}"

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

echo "Unlock KeePassXC to read the NAS backup credentials."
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

AWS_ACCESS_KEY_ID="$(get_secret nas-remote-access-key-id)"
AWS_SECRET_ACCESS_KEY="$(get_secret nas-remote-secret-access-key)"
RESTIC_PASSWORD="$(get_secret nas-restic-repository-password)"
unset secret_notes

restic_cmd() {
  AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" \
  AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY" \
  AWS_DEFAULT_REGION="$AWS_DEFAULT_REGION" \
  RESTIC_REPOSITORY="$RESTIC_REPOSITORY" \
  RESTIC_PASSWORD="$RESTIC_PASSWORD" \
  RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR" \
    restic "$@"
}

expand_home_path() {
  case "$1" in
    "~") printf '%s' "$HOME" ;;
    "~/"*) printf '%s/%s' "$HOME" "${1:2}" ;;
    *) printf '%s' "$1" ;;
  esac
}

echo
echo "Available snapshots:"
restic_cmd snapshots
printf '\n'
read -r -p "Snapshot ID to restore [latest]: " snapshot
snapshot="${snapshot:-latest}"

read -r -p "Restore (1) one file or (2) the entire snapshot? [1]: " restore_mode
restore_mode="${restore_mode:-1}"

if [[ "$restore_mode" == 2 ]]; then
  default_destination="$HOME/Desktop/restic-restore"
  read -r -p "New restore directory [$default_destination]: " destination
  destination="$(expand_home_path "${destination:-$default_destination}")"

  if [[ -e "$destination" ]]; then
    echo "ERROR: Destination already exists; choose a new directory to avoid overwriting files: $destination" >&2
    exit 1
  fi

  mkdir -p "$(dirname "$destination")"
  mkdir "$destination"
  echo "Restoring the full snapshot into $destination"
  if ! restic_cmd restore "$snapshot" --target "$destination"; then
    echo "ERROR: Restore failed. Any partially restored files remain in $destination." >&2
    exit 1
  fi
  echo "Restored the full snapshot under: $destination"
  exit 0
elif [[ "$restore_mode" != 1 ]]; then
  echo "ERROR: Choose 1 for one file or 2 for the full snapshot." >&2
  exit 1
fi

printf '\nSearch for a filename or path pattern (for example, IMG_1234.HEIC): '
IFS= read -r search_pattern
if [[ -z "$search_pattern" ]]; then
  echo "ERROR: A search pattern is required." >&2
  exit 1
fi

printf '\nMatching files and paths:\n'
if ! restic_cmd find --snapshot "$snapshot" "$search_pattern"; then
  echo "ERROR: Restic could not search that snapshot." >&2
  exit 1
fi

printf '\nCopy one exact file path from the results above.\n'
read -r -p "File path to restore: " file_path
if [[ -z "$file_path" ]]; then
  echo "ERROR: A file path is required." >&2
  exit 1
fi

file_name="${file_path##*/}"
default_destination="$HOME/Desktop/$file_name"
read -r -p "Restore destination [$default_destination]: " destination
destination="$(expand_home_path "${destination:-$default_destination}")"

if [[ -d "$destination" ]]; then
  echo "ERROR: Choose a file path, not a directory: $destination" >&2
  exit 1
fi

if [[ -e "$destination" ]]; then
  read -r -p "Destination exists. Overwrite it? [y/N]: " overwrite
  case "$overwrite" in
    y|Y|yes|YES) ;;
    *) echo "Restore cancelled."; exit 0 ;;
  esac
fi

destination_dir="$(dirname "$destination")"
mkdir -p "$destination_dir"
temporary_dir="$(mktemp -d "$destination.tmp.XXXXXX")"
trap 'rm -rf "$temporary_dir"' EXIT

echo "Restoring $file_path"
if ! restic_cmd restore "$snapshot" --include "$file_path" --target "$temporary_dir"; then
  echo "ERROR: Restic could not restore the selected path." >&2
  exit 1
fi

restored_file="$temporary_dir/${file_path#/}"
if [[ ! -f "$restored_file" ]]; then
  echo "ERROR: The selected path did not restore as a file: $file_path" >&2
  exit 1
fi

mv -f "$restored_file" "$destination"
rm -rf "$temporary_dir"
trap - EXIT
echo "Restored file to: $destination"
