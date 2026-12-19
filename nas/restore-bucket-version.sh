#!/usr/bin/env bash

# Unlike restore.sh, this reconstructs the Restic repository from S3 object
# versions at a chosen time, for bucket-wide recovery after overwrites/deletions.
# The result is a local repository copy; restore.sh operates on the live S3 repo.

set -euo pipefail

KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/Documents/misc/personal.kdbx}"
KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"
S3_BUCKET="nas-backup-790055257995-us-east-1-an"
S3_PREFIX="restic"
AWS_DEFAULT_REGION="us-east-1"

for command_name in keepassxc-cli rclone; do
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

echo "Unlock KeePassXC to read the elevated NAS Restic credentials."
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

AWS_ACCESS_KEY_ID="$(get_secret nas-restic-prune-access-key-id)"
AWS_SECRET_ACCESS_KEY="$(get_secret nas-restic-prune-secret-access-key)"
unset secret_notes
trap 'unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY' EXIT

read -r -p "Restore S3 state from how many days ago? [7]: " days
days="${days:-7}"
if [[ ! "$days" =~ ^[1-9][0-9]?$ ]] || (( days > 89 )); then
  echo "ERROR: Enter a whole number from 1 to 89 (the bucket retains versions for 90 days)." >&2
  exit 1
fi
version_at="${days}d"

read -r -p "Choose (1) test one small Restic object or (2) copy the full repository? [1]: " mode
mode="${mode:-1}"
if [[ "$mode" != 1 && "$mode" != 2 ]]; then
  echo "ERROR: Choose 1 for the small-object test or 2 for the full repository copy." >&2
  exit 1
fi

if [[ "$mode" == 1 ]]; then
  default_target="$HOME/Desktop/nas-restic-version-test-${days}d-$(date +%Y%m%d-%H%M%S)"
  copy_description="only the small Restic repository config object"
else
  default_target="$HOME/Desktop/nas-restic-bucket-${days}d-$(date +%Y%m%d-%H%M%S)"
  copy_description="the full Restic repository"
fi
read -r -p "Local destination directory [$default_target]: " target
target="${target:-$default_target}"

if [[ -L "$target" ]]; then
  echo "ERROR: Refusing to use a symbolic link as the destination." >&2
  exit 1
fi
if [[ -e "$target" ]]; then
  if [[ ! -d "$target" ]]; then
    echo "ERROR: Destination exists and is not a directory: $target" >&2
    exit 1
  fi
  shopt -s dotglob nullglob
  existing_entries=("$target"/*)
  shopt -u dotglob nullglob
  if (( ${#existing_entries[@]} > 0 )); then
    echo "ERROR: Destination directory is not empty: $target" >&2
    exit 1
  fi
fi

printf '\n'
echo "Source: s3://$S3_BUCKET/$S3_PREFIX as of approximately $days day(s) ago"
echo "Destination: $target"
if [[ "$mode" == 1 ]]; then
  echo "This downloads $copy_description to test historical version access."
  echo "It does not verify that the full repository can be restored."
else
  echo "This downloads $copy_description from S3. Glacier Instant Retrieval fees may apply."
fi
echo "The S3 view is read-only; the script will not change the bucket."
read -r -p "Type RESTORE to continue: " confirmation
if [[ "$confirmation" != "RESTORE" ]]; then
  echo "Restore cancelled."
  exit 0
fi

# Supply rclone's remote config through this process environment, not a config file or argv.
export RCLONE_CONFIG=/dev/null
export RCLONE_CONFIG_HOMELAB_TYPE=s3
export RCLONE_CONFIG_HOMELAB_PROVIDER=AWS
export RCLONE_CONFIG_HOMELAB_ENV_AUTH=false
export RCLONE_CONFIG_HOMELAB_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID"
export RCLONE_CONFIG_HOMELAB_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_HOMELAB_REGION="$AWS_DEFAULT_REGION"
export RCLONE_CONFIG_HOMELAB_NO_CHECK_BUCKET=true
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY

echo "Copying the versioned S3 view; rclone will show transfer progress."
if [[ "$mode" == 1 ]]; then
  mkdir -p "$target"
  rclone copyto "homelab:$S3_BUCKET/$S3_PREFIX/config" "$target/config" \
    --s3-version-at "$version_at" \
    --progress \
    --stats 10s
else
  rclone copy "homelab:$S3_BUCKET/$S3_PREFIX" "$target" \
    --s3-version-at "$version_at" \
    --progress \
    --stats 10s
fi

echo "Restore copy complete: $target"
