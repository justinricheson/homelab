#!/bin/bash

set -e
set -o pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user home-assistant)"

VERSION_HA_HELM=0.3.96 # https://github.com/pajikos/home-assistant-helm-chart - helm search repo pajikos/home-assistant --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add pajikos http://pajikos.github.io/home-assistant-helm-chart

echo -e "\n\nInstalling home-assistant-prep"
echo -e "=========================================================================================="
helm upgrade home-assistant-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace home-assistant \
  --create-namespace \
  --install

echo -e "\n\nInstalling home-assistant"
echo -e "=========================================================================================="
helm upgrade home-assistant pajikos/home-assistant \
  --version $VERSION_HA_HELM \
  --values "$DIR/values.yaml" \
  --namespace home-assistant \
  --create-namespace \
  --install

echo "Waiting for Home Assistant before reconciling its owner account"
kubectl wait --namespace home-assistant \
  --for=condition=Ready pod \
  -l app.kubernetes.io/instance=home-assistant \
  --timeout=10m

HA_USERNAME="$(k0s_secret_get "${SERVICE_USER}-username")"
HA_PASSWORD="$(k0s_secret_get "${SERVICE_USER}-password")"
HA_OLD_PASSWORD=""
if HA_OLD_PASSWORD="$(k0s_secret_get "${SERVICE_USER}-password-old" 2>/dev/null)"; then
  :
fi
case "$HA_USERNAME$HA_PASSWORD$HA_OLD_PASSWORD" in
  *$'\n'*|*$'\r'*)
    echo "ERROR: Home Assistant credentials must be single-line values." >&2
    exit 1
    ;;
esac
HA_POD="$(kubectl get pods --namespace home-assistant \
  -l app.kubernetes.io/instance=home-assistant \
  -o jsonpath='{.items[0].metadata.name}')"
if [[ -z "$HA_POD" ]]; then
  echo "ERROR: Could not find the Home Assistant pod for owner provisioning." >&2
  exit 1
fi
printf '%s\0%s\0%s' "$HA_USERNAME" "$HA_PASSWORD" "$HA_OLD_PASSWORD" \
  | kubectl exec --namespace home-assistant -i "$HA_POD" -- \
      python3 -c "$(cat "$DIR/scripts/provision-owner.py")"
