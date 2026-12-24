#!/bin/sh

set -u

publish_status() {
  status="$1"
  timestamp="$(date -u +%FT%TZ)"
  printf '{"status":"%s","time":"%s"}\n' "$status" "$timestamp" > "/status/$status"
}

publish_status start

select_sample_file() {
  attempt=0
  while [ "$attempt" -lt 64 ]; do
    directory="$SOURCE_PATH"
    depth=0

    while [ "$depth" -lt 128 ]; do
      sample_seed="$(od -An -N4 -tu4 /dev/urandom | tr -d ' ')"
      if [ "$directory" = "$SOURCE_PATH" ]; then
        candidate="$(find "$directory" -mindepth 1 -maxdepth 1 \
          -path "$SOURCE_PATH/#Recycle" -prune -o \
          \( -type d -o \( -type f -size -16777216c \) \) -print |
          awk -v seed="$sample_seed" 'BEGIN { srand(seed) } { count++; if (rand() < 1 / count) selected = $0 } END { if (count) print selected }')"
      else
        candidate="$(find "$directory" -mindepth 1 -maxdepth 1 \
          \( -type d -o \( -type f -size -16777216c \) \) -print |
          awk -v seed="$sample_seed" 'BEGIN { srand(seed) } { count++; if (rand() < 1 / count) selected = $0 } END { if (count) print selected }')"
      fi

      [ -z "$candidate" ] && break
      if [ -d "$candidate" ]; then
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

cleanup_verify_dir() {
  [ -n "${verify_dir:-}" ] || return 0
  [ -d "$verify_dir" ] || return 0
  chmod -R u+rwX "$verify_dir" 2>/dev/null || true
  rm -rf "$verify_dir"
}

restic cat config >/dev/null 2>&1
repo_status=$?
backup_status=0
sample_status=0
checksum_mismatch=0
sample_path=""
sample_checksum=""

if [ "$repo_status" -eq 10 ]; then
  echo "Initializing Restic repository"
  restic init || backup_status=$?
elif [ "$repo_status" -ne 0 ]; then
  echo "ERROR: Could not open Restic repository (exit status $repo_status)." >&2
  backup_status="$repo_status"
fi

if [ "$backup_status" -eq 0 ]; then
  if ! command -v sha256sum >/dev/null 2>&1; then
    echo "ERROR: sha256sum is required for the Restic restore check." >&2
    sample_status=1
  else
    echo "Selecting random file for restore verification..."
    sample_started="$(date +%s)"
    if sample_path="$(select_sample_file)"; then
      sample_finished="$(date +%s)"
      sample_size="size unavailable"
      if sample_bytes="$(stat -c %s "$sample_path")"; then
        sample_size="$(awk -v bytes="$sample_bytes" 'BEGIN {
          if (bytes < 1048576) printf "%d bytes", bytes
          else printf "%.1f MiB", bytes / 1048576
        }')"
      fi
      printf 'Selected %s (%s) in %s seconds.\n' "$sample_path" "$sample_size" "$((sample_finished - sample_started))"
    else
      sample_path=""
      sample_finished="$(date +%s)"
      echo "NAS random-descent sample selection found no eligible file after $((sample_finished - sample_started)) seconds."
    fi

    if [ -z "$sample_path" ]; then
      echo "ERROR: Could not select a regular NAS file smaller than 16 MiB for the Restic restore check." >&2
      sample_status=1
    else
      if ! sample_hash_output="$(sha256sum "$sample_path")"; then
        echo "ERROR: Could not checksum the selected NAS file." >&2
        sample_status=1
      else
        sample_checksum="${sample_hash_output%% *}"
        if [ -z "$sample_checksum" ]; then
          echo "ERROR: Could not checksum the selected NAS file." >&2
          sample_status=1
        fi
      fi
    fi
  fi
fi

if [ "$backup_status" -eq 0 ]; then
  restic backup --host nas --exclude "$SOURCE_PATH/#Recycle/**" "$SOURCE_PATH" || backup_status=$?
fi

if [ "$backup_status" -eq 0 ]; then
  if [ "$sample_status" -eq 0 ]; then
    verify_dir="$(mktemp -d /tmp/restic-verify.XXXXXX)" || sample_status=1
    if [ "$sample_status" -eq 0 ]; then
      trap 'cleanup_verify_dir' EXIT
      trap 'cleanup_verify_dir; exit 1' HUP INT TERM

      if ! restic snapshots --latest 1 --host nas --path "$SOURCE_PATH" --json > "$verify_dir/snapshots.json"; then
        echo "ERROR: Could not identify the latest NAS snapshot for the Restic restore check." >&2
        sample_status=1
      else
        snapshot_id="$(jq -r '.[0].id // empty' "$verify_dir/snapshots.json")"
        if [ -z "$snapshot_id" ]; then
          echo "ERROR: Could not identify the latest NAS snapshot for the Restic restore check." >&2
          sample_status=1
        elif ! restic restore "$snapshot_id" --target "$verify_dir" --include "$sample_path"; then
          echo "ERROR: Could not restore the sampled file from the latest NAS snapshot." >&2
          sample_status=1
        else
          restored_file="$verify_dir$sample_path"
          if [ ! -f "$restored_file" ]; then
            echo "ERROR: Restic completed without restoring the sampled file." >&2
            sample_status=1
          elif ! restored_hash_output="$(sha256sum "$restored_file")"; then
            echo "ERROR: Could not checksum the restored file." >&2
            sample_status=1
          else
            restored_checksum="${restored_hash_output%% *}"
            if [ -z "$restored_checksum" ]; then
              echo "ERROR: Could not checksum the restored file." >&2
              sample_status=1
            elif [ "$sample_checksum" != "$restored_checksum" ]; then
              echo "ERROR: Restored file checksum does not match the sampled NAS file." >&2
              sample_status=1
              checksum_mismatch=1
            fi
          fi
        fi
      fi

      if [ "$sample_status" -eq 0 ]; then
        echo "Restore verification passed. SHA-256 checksums match."
      fi

      cleanup_verify_dir || sample_status=1
      trap - EXIT HUP INT TERM
    else
      echo "ERROR: Could not create a temporary directory for the Restic restore check." >&2
    fi
  fi
  if [ "$sample_status" -ne 0 ]; then
    if [ "$checksum_mismatch" -eq 1 ]; then
      backup_status=42
    else
      backup_status=1
    fi
  fi
fi

if [ "$backup_status" -eq 0 ]; then
  publish_status success
else
  publish_status failure
fi

touch /status/done
exit "$backup_status"
