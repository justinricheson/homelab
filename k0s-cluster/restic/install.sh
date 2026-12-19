#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_SMB_CSI_HELM=1.20.4  # https://github.com/kubernetes-csi/csi-driver-smb - helm search repo csi-driver-smb/csi-driver-smb --versions | head -5
VERSION_RESTIC_IMG=0.20.0    # https://hub.docker.com/r/restic/restic/tags
VERSION_MOSQUITTO_IMG=2.1.4-alpine # https://hub.docker.com/_/eclipse-mosquitto/tags

k0s_apply_env_secret restic nas-readonly-auth \
  username nas-readonly-username \
  password nas-readonly-password
k0s_apply_env_secret restic nas-backup-s3 \
  AWS_ACCESS_KEY_ID nas-restic-backup-access-key-id \
  AWS_SECRET_ACCESS_KEY nas-restic-backup-secret-access-key
k0s_apply_env_secret restic restic-repository-auth \
  password nas-restic-repository-password
k0s_ensure_namespace restic

helm repo add csi-driver-smb https://kubernetes-csi.github.io/csi-driver-smb

echo -e "\n\nInstalling csi-driver-smb"
echo -e "=========================================================================================="
helm upgrade csi-driver-smb csi-driver-smb/csi-driver-smb \
  --version "$VERSION_SMB_CSI_HELM" \
  --namespace kube-system \
  --set linux.kubelet=/var/lib/k0s/kubelet \
  --install

echo -e "\n\nInstalling restic"
echo -e "=========================================================================================="
helm upgrade restic "$DIR" \
  --values "$DIR/values.yaml" \
  --set-string backup.timeZone="$TIMEZONE" \
  --set-string mqtt.host="$MQTT_HOST" \
  --set mqtt.port="$MQTT_PORT" \
  --set-string nas.share="$NAS_SHARE_BACKUP_SMB_URI" \
  --set backup.image.tag="$VERSION_RESTIC_IMG" \
  --set mqtt.image.tag="$VERSION_MOSQUITTO_IMG" \
  --namespace restic \
  --create-namespace \
  --install
