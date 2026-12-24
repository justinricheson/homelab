#!/usr/bin/env bash

set -euo pipefail

KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/sync/docs/misc/personal.kdbx}"
KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"
BACKUP_VOLUME="${BACKUP_VOLUME:-}"
RESTIC_REPOSITORY="${EXTERNAL_RESTIC_REPOSITORY:-}"
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${TMPDIR:-/tmp}/nas-restic-external-cache}"
NAS_SERVER="${NAS_SERVER:-10.10.0.50}"
NAS_SHARE="${NAS_SHARE:-backup}"
SOURCE_PATH="${NAS_SOURCE_MOUNT:-}"

select_backup_volume() {
  local candidate mount_line selected=0 key index
  local -a volumes=()

  shopt -s nullglob
  for candidate in /Volumes/*; do
    [[ -d "$candidate" && ! -L "$candidate" && -w "$candidate" ]] || continue
    mount_line="$(mount | grep -F " on $candidate (" || true)"
    [[ -n "$mount_line" && "$mount_line" != *"(smbfs,"* ]] || continue
    volumes+=("$candidate")
  done
  shopt -u nullglob

  if [[ "${#volumes[@]}" -eq 0 ]]; then
    echo "ERROR: No writable local volumes are mounted under /Volumes." >&2
    return 1
  fi

  echo "Select the external Restic target volume (up/down, Return):"
  for index in "${!volumes[@]}"; do
    if [[ "$index" -eq "$selected" ]]; then
      printf '  > %s\n' "${volumes[$index]}"
    else
      printf '    %s\n' "${volumes[$index]}"
    fi
  done

  while IFS= read -rsn1 key; do
    case "$key" in
      $'\x1b')
        IFS= read -rsn2 key || true
        case "$key" in
          '[A') (( selected > 0 )) && selected=$((selected - 1)) ;;
          '[B') (( selected + 1 < ${#volumes[@]} )) && selected=$((selected + 1)) ;;
        esac
        ;;
      '') break ;;
    esac

    printf '\033[%dA' "${#volumes[@]}"
    for index in "${!volumes[@]}"; do
      if [[ "$index" -eq "$selected" ]]; then
        printf '\r\033[K  > %s\n' "${volumes[$index]}"
      else
        printf '\r\033[K    %s\n' "${volumes[$index]}"
      fi
    done
  done

  BACKUP_VOLUME="${volumes[$selected]}"
  echo "Selected target: $BACKUP_VOLUME"
}

for command_name in keepassxc-cli restic jq shasum osascript diskutil; do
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
if [[ -z "${BACKUP_VOLUME:-}" ]]; then
  select_backup_volume
fi
RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-$BACKUP_VOLUME/restic}"
backup_mount_line="$(mount | grep -F " on $BACKUP_VOLUME (" || true)"
if [[ -z "$backup_mount_line" || "$backup_mount_line" == *"(smbfs,"* ]]; then
  echo "ERROR: The selected target is not a mounted local volume: $BACKUP_VOLUME" >&2
  exit 1
fi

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

NAS_USERNAME="$(get_secret nas-readonly-username)"
RESTIC_PASSWORD="$(get_secret nas-restic-repository-password)"
unset secret_notes
SOURCE_MOUNTED_BY_SCRIPT=0

cleanup() {
  local exit_status=$?
  trap - EXIT
  if [[ "$SOURCE_MOUNTED_BY_SCRIPT" -eq 1 ]]; then
    echo "Unmounting the NAS source share."
    diskutil unmount "$SOURCE_PATH" \
      || echo "WARNING: Could not unmount $SOURCE_PATH; unmount it manually." >&2
  fi
  unset NAS_USERNAME RESTIC_PASSWORD
  return "$exit_status"
}
trap cleanup EXIT

apple_string() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "$value"
}

if [[ -n "$SOURCE_PATH" ]]; then
  source_mount_line="$(mount | grep -F " on $SOURCE_PATH (" || true)"
  if [[ -z "$source_mount_line" ]]; then
    echo "ERROR: NAS_SOURCE_MOUNT is set but is not mounted: $SOURCE_PATH" >&2
    exit 1
  fi
else
  existing_source_mount="$(mount | grep -F "//$NAS_USERNAME@$NAS_SERVER/$NAS_SHARE on " | head -n 1 || true)"
  if [[ -n "$existing_source_mount" ]]; then
    SOURCE_PATH="${existing_source_mount#* on }"
    SOURCE_PATH="${SOURCE_PATH% (smbfs,*}"
    source_mount_line="$existing_source_mount"
  else
    mount_url_literal="$(apple_string "smb://$NAS_SERVER/$NAS_SHARE")"
    username_literal="$(apple_string "$NAS_USERNAME")"
    echo "Mounting //$NAS_SERVER/$NAS_SHARE as the current Mac user."
    if ! SOURCE_PATH="$(osascript 2>/dev/null <<EOF
set mountedVolume to mount volume $mount_url_literal as user name $username_literal
return POSIX path of mountedVolume
EOF
)"; then
      echo "ERROR: macOS could not mount the NAS backup share." >&2
      exit 1
    fi
    SOURCE_PATH="${SOURCE_PATH%/}"
    SOURCE_MOUNTED_BY_SCRIPT=1
    source_mount_line="$(mount | grep -F " on $SOURCE_PATH (" || true)"
  fi
fi
if [[ "$source_mount_line" != *"(smbfs,"* \
  || "$source_mount_line" != *"/$NAS_SHARE on $SOURCE_PATH (smbfs,"* ]]; then
  echo "ERROR: $SOURCE_PATH is not a mounted SMB share named $NAS_SHARE." >&2
  exit 1
fi
if [[ ! -r "$SOURCE_PATH" || ! -x "$SOURCE_PATH" ]]; then
  echo "ERROR: The NAS mount is not readable by the current user: $SOURCE_PATH" >&2
  exit 1
fi
export SOURCE_PATH RESTIC_REPOSITORY RESTIC_PASSWORD RESTIC_CACHE_DIR
export RESTIC_HOST=nas
export RESTIC_EXCLUDE="$SOURCE_PATH/#Recycle/**"

checksum_file() {
  shasum -a 256 "$1" | awk '{print $1}'
}

select_sample_file() {
  local attempt=0 directory depth sample_seed candidate
  while [[ "$attempt" -lt 64 ]]; do
    directory="$SOURCE_PATH"
    depth=0

    while [[ "$depth" -lt 128 ]]; do
      sample_seed="$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
      if [[ "$directory" == "$SOURCE_PATH" ]]; then
        candidate="$(find "$directory" -mindepth 1 -maxdepth 1 \
          -path "$SOURCE_PATH/#Recycle" -prune -o \
          \( -type d -o \( -type f -size -16777216c \) \) -print |
          awk -v seed="$sample_seed" 'BEGIN { srand(seed) } { count++; if (rand() < 1 / count) selected = $0 } END { if (count) print selected }')"
      else
        candidate="$(find "$directory" -mindepth 1 -maxdepth 1 \
          \( -type d -o \( -type f -size -16777216c \) \) -print |
          awk -v seed="$sample_seed" 'BEGIN { srand(seed) } { count++; if (rand() < 1 / count) selected = $0 } END { if (count) print selected }')"
      fi

      [[ -z "$candidate" ]] && break
      if [[ -d "$candidate" ]]; then
        directory="$candidate"
        depth=$((depth + 1))
      else
        printf '%s\n' "$candidate"
        return 0
      fi
    done

    attempt=$((attempt + 1))
  done
  return 1
}

run_restic_backup() {
  local repo_status sample_started sample_finished sample_path sample_checksum
  local sample_size sample_bytes
  local snapshot_json snapshot_id restored_file restored_checksum

  repo_status=0
  restic cat config >/dev/null 2>&1 || repo_status=$?
  if [[ "$repo_status" -eq 10 ]]; then
    case "$RESTIC_REPOSITORY" in
      /*)
        if [[ -d "$RESTIC_REPOSITORY" ]] \
          && find "$RESTIC_REPOSITORY" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
          echo "ERROR: Local repository path is non-empty but is not an openable Restic repository." >&2
          return 1
        fi
        ;;
    esac
    echo "Initializing Restic repository."
    restic init || { echo "ERROR: Could not initialize the Restic repository." >&2; return 1; }
  elif [[ "$repo_status" -ne 0 ]]; then
    echo "ERROR: Could not open the Restic repository (exit status $repo_status)." >&2
    return 1
  fi

  echo "Selecting random file for restore verification..."
  sample_started="$(date +%s)"
  if ! sample_path="$(select_sample_file)" || [[ -z "$sample_path" ]]; then
    sample_finished="$(date +%s)"
    echo "ERROR: Could not select an eligible NAS file after $((sample_finished - sample_started)) seconds." >&2
    return 1
  fi
  sample_finished="$(date +%s)"
  sample_size="size unavailable"
  if sample_bytes="$(stat -f %z "$sample_path")"; then
    sample_size="$(awk -v bytes="$sample_bytes" 'BEGIN {
      if (bytes < 1048576) printf "%d bytes", bytes
      else printf "%.1f MiB", bytes / 1048576
    }')"
  fi
  printf 'Selected %s (%s) in %s seconds.\n' "$sample_path" "$sample_size" "$((sample_finished - sample_started))"
  if ! sample_checksum="$(checksum_file "$sample_path")" || [[ -z "$sample_checksum" ]]; then
    echo "ERROR: Could not checksum the selected NAS file." >&2
    return 1
  fi

  echo "Backing up $SOURCE_PATH."
  if ! restic backup --host "$RESTIC_HOST" --exclude "$RESTIC_EXCLUDE" "$SOURCE_PATH"; then
    echo "ERROR: Restic backup failed." >&2
    return 1
  fi

  verify_dir="$(mktemp -d "${TMPDIR:-/tmp}/restic-verify.XXXXXX")" || {
    echo "ERROR: Could not create a temporary directory for the restore check." >&2
    return 1
  }
  cleanup_verify_dir() {
    [[ -d "$verify_dir" ]] || return 0
    chmod -R u+rwX "$verify_dir" 2>/dev/null || true
    rm -rf "$verify_dir"
  }
  trap 'cleanup_verify_dir' EXIT
  trap 'cleanup_verify_dir; exit 1' HUP INT TERM

  if ! snapshot_json="$(restic snapshots --latest 1 --host "$RESTIC_HOST" --path "$SOURCE_PATH" --json)"; then
    echo "ERROR: Could not identify the latest NAS snapshot for the restore check." >&2
    return 1
  fi
  snapshot_id="$(printf '%s\n' "$snapshot_json" | jq -r '.[0].id // empty')"
  if [[ -z "$snapshot_id" ]]; then
    echo "ERROR: Could not identify the latest NAS snapshot for the restore check." >&2
    return 1
  fi
  echo "Restoring the sampled file from snapshot $snapshot_id for SHA-256 verification."
  if ! restic restore "$snapshot_id" --target "$verify_dir" --include "$sample_path"; then
    echo "ERROR: Could not restore the sampled file." >&2
    return 1
  fi
  restored_file="$verify_dir$sample_path"
  if [[ ! -f "$restored_file" ]]; then
    echo "ERROR: Restic completed without restoring the sampled file." >&2
    return 1
  fi
  if ! restored_checksum="$(checksum_file "$restored_file")" || [[ -z "$restored_checksum" ]]; then
    echo "ERROR: Could not checksum the restored file." >&2
    return 1
  fi
  if [[ "$sample_checksum" != "$restored_checksum" ]]; then
    echo "ERROR: Restored file SHA-256 does not match the NAS source." >&2
    return 42
  fi
  echo "Restore verification passed. SHA-256 checksums match."
}

if ( run_restic_backup ); then
  exit 0
else
  exit "$?"
fi
