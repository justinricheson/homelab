#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_LONGHORN_HELM=1.13.0 # https://longhorn.io - helm search repo longhorn --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add longhorn https://charts.longhorn.io

echo -e "\n\nInstalling longhorn-prep"
echo -e "=========================================================================================="
helm upgrade longhorn-prep "$DIR/prep" \
  --reset-values \
  --values "$DIR/prep/values.yaml" \
  --namespace longhorn-system \
  --create-namespace \
  --install
k0s_apply_env_secret longhorn-system cifs-secret \
  CIFS_USERNAME nas-readwrite-username \
  CIFS_PASSWORD nas-readwrite-password

echo -e "\n\nInstalling longhorn"
echo -e "=========================================================================================="
helm upgrade longhorn longhorn/longhorn \
  --version $VERSION_LONGHORN_HELM \
  --values "$DIR/values.yaml" \
  --set-string defaultBackupStore.backupTarget="$NAS_SHARE_BACKUP_CIFS_URI/devices/longhorn-system" \
  --namespace longhorn-system \
  --create-namespace \
  --install
"$DIR/scripts/tag-longhorn.sh"

echo -e "\n\nInstalling longhorn-post"
echo -e "=========================================================================================="
helm upgrade longhorn-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string target.url="$NAS_SHARE_BACKUP_CIFS_URI/devices/longhorn" \
  --namespace longhorn-system \
  --create-namespace \
  --install
k0s_apply_basic_auth_secret longhorn-system longhorn-ui-auth-secret common-username common-password
