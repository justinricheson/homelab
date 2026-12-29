#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init
echo -e "\n\nInstalling longhorn"
echo -e "=========================================================================================="

VERSION_LONGHORN_HELM=1.13.0 # https://longhorn.io - helm search repo longhorn --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add longhorn https://charts.longhorn.io

helm upgrade longhorn-prep "$DIR/prep" \
  --reset-values \
  --values "$DIR/prep/values.yaml" \
  --namespace longhorn-system \
  --create-namespace \
  --install
k0s_apply_env_secret longhorn-system cifs-secret \
  CIFS_USERNAME nas-readwrite-username \
  CIFS_PASSWORD nas-readwrite-password

helm upgrade longhorn longhorn/longhorn \
  --version $VERSION_LONGHORN_HELM \
  --values "$DIR/values.yaml" \
  --set-string defaultBackupStore.backupTarget="$NAS_SHARE_BACKUP_CIFS_URI/devices/longhorn-system" \
  --namespace longhorn-system \
  --create-namespace \
  --install

helm upgrade longhorn-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string target.url="$NAS_SHARE_BACKUP_CIFS_URI/devices/longhorn" \
  --namespace longhorn-system \
  --create-namespace \
  --install
