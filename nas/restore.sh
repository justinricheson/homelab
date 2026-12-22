#!/usr/bin/env bash

set -euo pipefail

KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/sync/docs/misc/personal.kdbx}"
KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"
AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
S3_REPOSITORY="s3:s3.amazonaws.com/nas-backup-790055257995-us-east-1-an/restic"
BACKUP_VOLUME="${BACKUP_VOLUME:-/Volumes/backup}"

for command_name in keepassxc-cli restic jq; do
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

read -r -p "Restore from (1) S3 or (2) the external drive? [1]: " repository_choice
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
  AWS_ACCESS_KEY_ID="$(get_secret nas-restic-backup-access-key-id)"
  AWS_SECRET_ACCESS_KEY="$(get_secret nas-restic-backup-secret-access-key)"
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

choose_option() {
  local title="$1" selected="$2"
  shift 2
  local options=("$@")
  local count=${#options[@]} visible=12 start=0 row index key key2 key3 changed

  if (( count == 0 )); then
    return 1
  fi
  if (( count < visible )); then
    visible="$count"
  fi
  if (( selected < 0 || selected >= count )); then
    selected=0
  fi
  if (( selected >= visible )); then
    start=$((selected - visible + 1))
  fi

  printf '\n%s\nUse Up/Down arrows, Enter to choose, q to cancel.\n' "$title"
  for ((row = 0; row < visible; row++)); do
    index=$((start + row))
    printf '\r\033[2K'
    if (( index < count )); then
      if (( index == selected )); then
        printf '\033[7m> %s\033[0m\n' "${options[index]}"
      else
        printf '  %s\n' "${options[index]}"
      fi
    else
      printf '\n'
    fi
  done
  printf '\r\033[2K[%d/%d]\n' "$((selected + 1))" "$count"

  while true; do
    key=""
    if ! IFS= read -r -s -n 1 key; then
      return 1
    fi
    changed=0
    case "$key" in
      $'\x1b')
        key2=""
        key3=""
        if IFS= read -r -s -n 1 -t 1 key2 && [[ "$key2" == "[" ]] \
          && IFS= read -r -s -n 1 -t 1 key3; then
          case "$key3" in
            A)
              if (( selected > 0 )); then
                selected=$((selected - 1))
                changed=1
              fi
              ;;
            B)
              if (( selected < count - 1 )); then
                selected=$((selected + 1))
                changed=1
              fi
              ;;
          esac
        fi
        ;;
      "")
        CHOSEN_INDEX="$selected"
        printf '\n'
        return 0
        ;;
      q|Q)
        printf '\n'
        return 1
        ;;
    esac

    if (( changed )); then
      if (( selected < start )); then
        start="$selected"
      elif (( selected >= start + visible )); then
        start=$((selected - visible + 1))
      fi
      printf '\033[%dA' "$((visible + 1))"
      for ((row = 0; row < visible; row++)); do
        index=$((start + row))
        printf '\r\033[2K'
        if (( index < count )); then
          if (( index == selected )); then
            printf '\033[7m> %s\033[0m\n' "${options[index]}"
          else
            printf '  %s\n' "${options[index]}"
          fi
        else
          printf '\n'
        fi
      done
      printf '\r\033[2K[%d/%d]\n' "$((selected + 1))" "$count"
    fi
  done
}

echo
echo "Restic source: $repository_name ($RESTIC_REPOSITORY)"
snapshot_json="$(restic_cmd snapshots --json)"
snapshot_records="$(printf '%s\n' "$snapshot_json" \
  | jq -r 'sort_by(.time)[] | [.id, .time, .hostname, (.paths | join(","))] | @tsv')"
snapshot_ids=()
snapshot_labels=()
while IFS=$'\t' read -r snapshot_id snapshot_time snapshot_host snapshot_paths; do
  [[ -z "$snapshot_id" ]] && continue
  snapshot_ids+=("$snapshot_id")
  snapshot_labels+=("${snapshot_time:0:19} | $snapshot_host | $snapshot_paths | ${snapshot_id:0:8}")
done <<< "$snapshot_records"

if (( ${#snapshot_ids[@]} == 0 )); then
  echo "ERROR: No Restic snapshots were found." >&2
  exit 1
fi

if ! choose_option "Choose a Restic snapshot:" "$(( ${#snapshot_ids[@]} - 1 ))" "${snapshot_labels[@]}"; then
  echo "Snapshot selection cancelled."
  exit 0
fi
snapshot="${snapshot_ids[$CHOSEN_INDEX]}"

read -r -p "Restore (1) one file or (2) the entire snapshot? [1]: " restore_mode
restore_mode="${restore_mode:-1}"

if [[ "$restore_mode" == 2 ]]; then
  default_target="$HOME/Desktop/restic-restore-$(date +%Y%m%d-%H%M%S)"
  read -r -p "Restic restore target directory [$default_target]: " target
  target="${target:-$default_target}"
  echo "Restic will restore the full snapshot to $target"
  restic_cmd restore "$snapshot" --target "$target"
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

if ! find_json="$(restic_cmd find --json --snapshot "$snapshot" "$search_pattern")"; then
  echo "ERROR: Restic could not search that snapshot." >&2
  exit 1
fi

matching_paths=()
matching_path_records="$(printf '%s\n' "$find_json" \
  | jq -r '[.[] | .matches[]? | select(.type == "file") | .path] | unique | .[]')"
while IFS= read -r file_path; do
  [[ -z "$file_path" ]] || matching_paths+=("$file_path")
done <<< "$matching_path_records"

if (( ${#matching_paths[@]} == 0 )); then
  echo "ERROR: No matching files were found in that snapshot." >&2
  exit 1
fi

if ! choose_option "Choose a file to restore:" 0 "${matching_paths[@]}"; then
  echo "File selection cancelled."
  exit 0
fi
file_path="${matching_paths[$CHOSEN_INDEX]}"

default_target="$HOME/Desktop/restic-restore-$(date +%Y%m%d-%H%M%S)"
read -r -p "Restic restore target directory [$default_target]: " target
target="${target:-$default_target}"
echo "Restic will restore the selected file to $target, preserving its snapshot path"
restic_cmd restore "$snapshot" --include "$file_path" --target "$target"
