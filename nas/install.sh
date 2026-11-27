#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
VAULT="Homelab"
ITEM="K0s Creds"
NAS_HOST="nas.local"

for command in op ssh sed; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "ERROR: $command is required to install the NAS backup script." >&2
    exit 1
  fi
done

if [[ ! -t 0 ]]; then
  echo "ERROR: Run this installer from an interactive terminal so 1Password can authenticate." >&2
  exit 1
fi

export OP_BIOMETRIC_UNLOCK_ENABLED=true
echo "Authenticating with 1Password. Approve the prompt in the 1Password app if requested." >&2
op vault get "$VAULT" >/dev/null

NAS_USER="$(op read "op://$VAULT/$ITEM/common-username")"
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

write_secret() {
  local name="$1" field="$2" value
  value="$(op read "op://$VAULT/$ITEM/$field")"
  case "$value" in
    *$'\n'*|*$'\r'*)
      echo "ERROR: 1Password field $field must be a single line." >&2
      return 1
      ;;
  esac
  printf "export %s='" "$name"
  printf '%s' "$value" | sed "s/'/'\\\\''/g"
  printf "'\n"
}

render_secrets() {
  write_secret MQTT_USER mqtt-username
  write_secret MQTT_PASS mqtt-password
  write_secret RCLONE_CONFIG_REMOTE_ACCESS_KEY_ID nas-remote-access-key-id
  write_secret RCLONE_CONFIG_REMOTE_SECRET_ACCESS_KEY nas-remote-secret-access-key
}

echo "Installing NAS backup credentials"
render_secrets \
  | nas_ssh 'umask 077; cat > "$HOME/secrets.env"; chmod 600 "$HOME/secrets.env"'

echo "Installing NAS backup script"
nas_ssh 'umask 077; cat > "$HOME/rclone.sh"; chmod 700 "$HOME/rclone.sh"' < "$DIR/rclone.sh"

echo "Installed rclone.sh and owner-only secrets.env in the NAS home directory."
