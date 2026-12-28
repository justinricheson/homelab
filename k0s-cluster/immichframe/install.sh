#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user immich:admin)"

FRAME_HOST="frame.$DOMAIN_HOME"
FRAME_AUTH="$(k0s_secret_get immichframe-auth-secret)"
IMMICH_USERNAME="$(k0s_secret_get "${SERVICE_USER}-username")"
IMMICH_PASSWORD="$(k0s_secret_get "${SERVICE_USER}-password")"

# Keep the Immich API key and tablet secret out of Helm release history.
k0s_ensure_namespace immichframe
PREVIOUS="$(kubectl get secret immichframe-settings --namespace immichframe \
  --ignore-not-found -o jsonpath='{.data.Settings\.json}')"
SETTINGS="$(printf '%s\0%s\0%s\0%s' "$IMMICH_USERNAME@$DOMAIN_HOME" "$IMMICH_PASSWORD" "$FRAME_AUTH" "$PREVIOUS" \
  | python3 "$DIR/scripts/provision.py" "photos.$DOMAIN_HOME")"
printf '%s' "$SETTINGS" | k0s_apply_file_secret immichframe immichframe-settings Settings.json
unset SETTINGS PREVIOUS IMMICH_PASSWORD FRAME_AUTH
SETTINGS_VERSION="$(kubectl get secret immichframe-settings --namespace immichframe \
  -o jsonpath='{.metadata.resourceVersion}')"

echo -e "\n\nInstalling immichframe"
echo -e "=========================================================================================="
helm upgrade immichframe "$DIR" \
  --values "$DIR/values.yaml" \
  --set-string ingress.dnsName="$FRAME_HOST" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string deployment.timezone="$TIMEZONE" \
  --set-string deployment.settingsVersion="$SETTINGS_VERSION" \
  --namespace immichframe \
  --create-namespace \
  --install

kubectl rollout status deployment/immichframe --namespace immichframe --timeout=5m
echo "ImmichFrame URL: https://$FRAME_HOST"
