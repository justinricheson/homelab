#!/bin/bash

# Unlock encrypted ADM shares after a reboot without enabling auto-mount.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../k0s-cluster/cluster-params.sh"
source "$DIR/../k0s-cluster/secrets.sh"

k0s_secrets_init
SERVICE_USER=user-01
admin_username="$(k0s_secret_get "${SERVICE_USER}-username")"
admin_password="$(k0s_secret_get "${SERVICE_USER}-password")"
volume_password="$(k0s_secret_get nas-volume-encryption-password)"
if [[ -z "$admin_username" || -z "$admin_password" || -z "$volume_password" ]]; then
  echo "ERROR: NAS login credentials and the volume encryption password are required." >&2
  exit 1
fi

printf '%s\0%s\0%s' "$admin_username" "$admin_password" "$volume_password" |
  python3 "$DIR/scripts/unlock.py" "https://nas.$DOMAIN_HOME" "$NAS_SHARE_BACKUP" "$NAS_SHARE_MEDIA"
