#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAS_HOST="nas.local"

for command in ssh sed; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "ERROR: $command is required to install the NAS backup script." >&2
    exit 1
  fi
done

source "$DIR/../k0s-cluster/scripts/secrets.sh"
k0s_secrets_init

NAS_USER="$(k0s_secret_get common-username)"
write_secret() {
  local name="$1" field="$2" value
  value="$(k0s_secret_get "$field")"
  case "$value" in
    *$'\n'*|*$'\r'*)
      echo "ERROR: KeePassXC field $field must be a single line." >&2
      return 1
      ;;
  esac
  printf "export %s='" "$name"
  printf '%s' "$value" | sed "s/'/'\\\\''/g"
  printf "'\n"
}

render_secrets() {
  write_secret MQTT_USER mqtt-username || return 1
  write_secret MQTT_PASS mqtt-password || return 1
  write_secret RCLONE_CONFIG_REMOTE_ACCESS_KEY_ID nas-remote-access-key-id || return 1
  write_secret RCLONE_CONFIG_REMOTE_SECRET_ACCESS_KEY nas-remote-secret-access-key || return 1
}

NAS_SECRETS="$(render_secrets)"

SSH_CONTROL_DIR="$(mktemp -d "/tmp/homelab-nas-ssh.XXXXXX")"
SSH_CONTROL_PATH="$SSH_CONTROL_DIR/%C"

cleanup_ssh() {
  ssh -S "$SSH_CONTROL_PATH" -O exit "$NAS_USER@$NAS_HOST" >/dev/null 2>&1 || true
  rmdir "$SSH_CONTROL_DIR" 2>/dev/null || true
}
trap cleanup_ssh EXIT

echo "Connecting to NAS"
ssh -M -N -f \
  -o ControlPath="$SSH_CONTROL_PATH" \
  -o ControlPersist=600 \
  "$NAS_USER@$NAS_HOST"

nas_ssh() {
  ssh -o ControlPath="$SSH_CONTROL_PATH" "$NAS_USER@$NAS_HOST" "$@"
}

echo "Installing NAS backup credentials"
printf '%s\n' "$NAS_SECRETS" \
  | nas_ssh 'umask 077; cat > "$HOME/secrets.env"; chmod 600 "$HOME/secrets.env"'
unset NAS_SECRETS

echo "Installing NAS backup script"
nas_ssh 'umask 077; cat > "$HOME/rclone.sh"; chmod 700 "$HOME/rclone.sh"' < "$DIR/rclone.sh"

echo "Installed rclone.sh and owner-only secrets.env in the NAS home directory."
