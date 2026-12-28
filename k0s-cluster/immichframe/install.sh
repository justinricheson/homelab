#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

FRAME_HOST="frame.$DOMAIN_HOME"
FRAME_AUTH="$(k0s_secret_get immichframe-auth-secret)"
# Keep the Immich API key and tablet secret out of Helm release history.
k0s_ensure_namespace immichframe
PREVIOUS="$(kubectl get secret immichframe-settings --namespace immichframe \
  --ignore-not-found -o jsonpath='{.data.Settings\.json}')"
FRAME_KEY="$(printf '%s' "$PREVIOUS" | openssl base64 -d -A | jq -r '.Accounts[0].ApiKey // empty')"
if [[ -z "$FRAME_KEY" ]]; then
  FRAME_KEY="$(k0s_secret_get immichframe-api-key)"
fi
SETTINGS="$(printf '%s\n%s\n' "$FRAME_AUTH" "$FRAME_KEY" | jq -Rn --slurpfile settings "$DIR/files/settings.json" '
  input as $auth | input as $key | $settings[0] | .General.AuthenticationSecret = $auth | .Accounts[0].ApiKey = $key')"
printf '%s' "$SETTINGS" | k0s_apply_file_secret immichframe immichframe-settings Settings.json
unset SETTINGS PREVIOUS FRAME_KEY FRAME_AUTH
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
