#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init
echo -e "\n\nInstalling technitium-dns"
echo -e "=========================================================================================="
SERVICE_USER=user-01
k0s_apply_env_secret technitium-dns technitium-dns-auth \
  username "${SERVICE_USER}-username" \
  current-password "${SERVICE_USER}-password-old" \
  new-password "${SERVICE_USER}-password"

VERSION_TECHNITIUM_IMG=15.6.2        # https://technitium.com/dns                            - curl -s "https://hub.docker.com/v2/repositories/technitium/dns-server/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5
VERSION_TECHNITIUM_CONFIG_IMG=v3.1.0 # https://github.com/ashtonian/technitium-configurator  - curl -s "https://api.github.com/repos/ashtonian/technitium-configurator/tags" | jq -r '.[].name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

helm upgrade technitium-dns "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_TECHNITIUM_IMG \
  --set-string service.ip="$IP_DNS" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace technitium-dns \
  --create-namespace \
  --install

kubectl rollout status deployment/technitium-dns --namespace technitium-dns --timeout=300s

helm upgrade technitium-dns-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set job.image.tag=$VERSION_TECHNITIUM_CONFIG_IMG \
  --set-string cluster.homeDomain="$DOMAIN_HOME" \
  --set-string cluster.traefikIp="$IP_PROXY" \
  --set-string cluster.mqttIp="$IP_MQTT" \
  --set-string cluster.syncthingIp="$IP_SYNCTHING" \
  --namespace technitium-dns \
  --create-namespace \
  --install

# Helm waits for the post chart's Job hook to finish on every install/upgrade.
DNS_USER="$(k0s_secret_get "$SERVICE_USER-username")"
DNS_PASS="$(k0s_secret_get "$SERVICE_USER-password")"
OIDC_SECRET="$(k0s_secret_get authelia-oidc-secret)"
printf '%s\0%s\0%s' "$DNS_USER" "$DNS_PASS" "$OIDC_SECRET" | python3 "$DIR/scripts/configure-sso.py" "$DOMAIN_HOME"
