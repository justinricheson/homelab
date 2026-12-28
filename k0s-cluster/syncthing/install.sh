#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

VERSION_SYNCTHING_IMG=2.2.0 # https://github.com/syncthing/syncthing/releases
VERSION_SMB_CSI_HELM=1.20.4 # https://github.com/kubernetes-csi/csi-driver-smb - helm search repo csi-driver-smb/csi-driver-smb --versions | head -5

# Keep direct GUI requests authenticated with a dedicated backend credential.
BACKEND_PASSWORD="$(kubectl get secret syncthing-backend -n tinyauth -o jsonpath='{.data.password}' | openssl base64 -d -A)"
if [[ ! "$BACKEND_PASSWORD" =~ ^[a-f0-9]{64}$ ]]; then
  echo "ERROR: Install tinyauth first to provision the Syncthing backend credential." >&2
  exit 1
fi
printf '%s' "$BACKEND_PASSWORD" | k0s_apply_file_secret syncthing syncthing-gui-auth password
unset BACKEND_PASSWORD
k0s_apply_env_secret syncthing nas-readwrite-auth \
  username nas-readwrite-username \
  password nas-readwrite-password
SYNCTHING_GUI_SECRET_VERSION="$(kubectl get secret syncthing-gui-auth --namespace syncthing \
  -o jsonpath='{.metadata.resourceVersion}')"
SYNCTHING_NAS_SECRET_VERSION="$(kubectl get secret nas-readwrite-auth --namespace syncthing \
  -o jsonpath='{.metadata.resourceVersion}')"

helm repo add csi-driver-smb https://kubernetes-csi.github.io/csi-driver-smb

echo -e "\n\nInstalling csi-driver-smb"
echo -e "=========================================================================================="
helm upgrade csi-driver-smb csi-driver-smb/csi-driver-smb \
  --version "$VERSION_SMB_CSI_HELM" \
  --namespace kube-system \
  --set linux.kubelet=/var/lib/k0s/kubelet \
  --install

echo -e "\n\nInstalling syncthing"
echo -e "=========================================================================================="
helm upgrade syncthing "$DIR" \
  --values "$DIR/values.yaml" \
  --set-string image.tag="$VERSION_SYNCTHING_IMG" \
  --set-string secretVersions.gui="$SYNCTHING_GUI_SECRET_VERSION" \
  --set-string secretVersions.nas="$SYNCTHING_NAS_SECRET_VERSION" \
  --set-string sync.serviceIp="$IP_SYNCTHING" \
  --set-string gui.dnsName="syncthing.$DOMAIN_HOME" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string nas.share="$NAS_SHARE_BACKUP_SMB_URI" \
  --namespace syncthing \
  --create-namespace \
  --install

kubectl rollout status deployment/syncthing --namespace syncthing --timeout=5m
echo "Syncthing device ID:"
kubectl exec --namespace syncthing deployment/syncthing -- \
  syncthing device-id --home=/var/syncthing
