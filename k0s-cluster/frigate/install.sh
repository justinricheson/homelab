#!/bin/bash

set -e
set -o pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_FRIGATE_HELM=7.8.0 # https://frigate.video - helm search repo blakeblackshear/frigate --versions | grep -v 'alpha\|beta\|rc' | head -5
VERSION_FRIGATE_IMG=0.18.4 # https://frigate.video - curl -s "https://api.github.com/repos/blakeblackshear/frigate/releases/latest" | jq -r '.tag_name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

helm repo add blakeblackshear https://blakeblackshear.github.io/blakeshome-charts

echo -e "\n\nInstalling frigate-prep"
echo -e "=========================================================================================="
helm upgrade frigate-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string volumes.media.share="$NAS_SHARE_MEDIA_SMB_URI" \
  --namespace frigate \
  --create-namespace \
  --install

k0s_apply_env_secret frigate nas-readwrite-auth \
  username nas-readwrite-username \
  password nas-readwrite-password

k0s_apply_env_secret frigate frigate-mqtt-auth \
  FRIGATE_MQTT_USER mqtt-username \
  FRIGATE_MQTT_PASSWORD mqtt-password

echo -e "\n\nInstalling frigate"
echo -e "=========================================================================================="
helm upgrade frigate blakeblackshear/frigate \
  --version $VERSION_FRIGATE_HELM \
  --values "$DIR/values.yaml" \
  --set image.tag=$VERSION_FRIGATE_IMG \
  --namespace frigate \
  --create-namespace \
  --install

echo "Waiting for Frigate before reconciling its user"
kubectl wait --namespace frigate \
  --for=condition=Ready pod \
  -l app.kubernetes.io/name=frigate,app.kubernetes.io/instance=frigate \
  --timeout=5m

FRIGATE_USERNAME="$(k0s_secret_get common-username)"
FRIGATE_PASSWORD="$(k0s_secret_get common-password)"
case "$FRIGATE_USERNAME$FRIGATE_PASSWORD" in
  *$'\n'*|*$'\r'*)
    echo "ERROR: Frigate username and password must be single-line values." >&2
    exit 1
    ;;
esac
FRIGATE_POD="$(kubectl get pods --namespace frigate \
  -l app.kubernetes.io/name=frigate,app.kubernetes.io/instance=frigate \
  -o jsonpath='{.items[0].metadata.name}')"
if [[ -z "$FRIGATE_POD" ]]; then
  echo "ERROR: Could not find the Frigate pod for user provisioning." >&2
  exit 1
fi
printf '%s\n%s\n' "$FRIGATE_USERNAME" "$FRIGATE_PASSWORD" \
  | kubectl exec --namespace frigate -i "$FRIGATE_POD" -- \
      python3 -c "$(cat "$DIR/provision-user.py")"

echo -e "\n\nInstalling frigate-post"
echo -e "=========================================================================================="
helm upgrade frigate-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace frigate \
  --create-namespace \
  --install
