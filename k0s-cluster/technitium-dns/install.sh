#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
k0s_apply_env_secret technitium-dns technitium-dns-auth \
  username common-username \
  current-password common-password-old \
  new-password common-password

VERSION_TECHNITIUM_IMG=15.6.2        # https://technitium.com/dns                            - curl -s "https://hub.docker.com/v2/repositories/technitium/dns-server/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5
VERSION_TECHNITIUM_CONFIG_IMG=v3.1.0 # https://github.com/ashtonian/technitium-configurator  - curl -s "https://api.github.com/repos/ashtonian/technitium-configurator/tags" | jq -r '.[].name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling technitium-dns"
echo -e "=========================================================================================="
helm upgrade technitium-dns "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_TECHNITIUM_IMG \
  --set-string service.ip="$IP_DNS" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace technitium-dns \
  --create-namespace \
  --install

echo -e "\n\nInstalling technitium-dns-post"
echo -e "=========================================================================================="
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
