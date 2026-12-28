#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user influxdb)"

VERSION_INFLUXDB_HELM=2.1.2 # https://www.influxdata.com/products/influxdb - helm search repo influxdata/influxdb2 --versions | grep -v 'alpha\|beta\|rc' | head -5
VERSION_INFLUXDB_IMG=2.10.3-alpine # https://hub.docker.com/_/influxdb - curl -s "https://hub.docker.com/v2/repositories/library/influxdb/tags?page_size=100" | jq -r '.results[].name' | grep -E '^2\.[0-9]+\.[0-9]+-alpine$' | sort -V | tail -5
INFLUX_USERNAME="$(k0s_secret_get "${SERVICE_USER}-username")"

helm repo add influxdata https://helm.influxdata.com

echo -e "\n\nInstalling influxdb"
echo -e "=========================================================================================="
helm upgrade influxdb influxdata/influxdb2 \
  --version $VERSION_INFLUXDB_HELM \
  --set image.tag="$VERSION_INFLUXDB_IMG" \
  --set-string adminUser.user="$INFLUX_USERNAME" \
  --values "$DIR/values.yaml" \
  --namespace influxdb \
  --create-namespace \
  --install

k0s_apply_env_secret influxdb influxdb-influxdb2-auth \
  admin-password "${SERVICE_USER}-password" \
  admin-token influxdb-admin-token

echo -e "\n\nInstalling influxdb-post"
echo -e "=========================================================================================="
helm upgrade influxdb-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace influxdb \
  --create-namespace \
  --install
k0s_run_installer "$DIR/post/scripts/setup-users.sh"
