#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

VERSION_GRAFANA_HELM=15.0.0 # https://github.com/grafana-community/helm-charts - helm search repo grafana-community/grafana --versions | head -5

helm repo add grafana-community https://grafana-community.github.io/helm-charts

echo -e "\n\nInstalling grafana-prep"
echo -e "=========================================================================================="
helm upgrade grafana-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string ingress.dnsName="grafana.$DOMAIN_HOME" \
  --namespace grafana \
  --create-namespace \
  --install

k0s_apply_env_secret grafana grafana-secrets \
  admin-user user-01-username \
  admin-password user-01-password \
  current-password user-01-password-old \
  new-password user-01-password

echo -e "\n\nInstalling grafana"
echo -e "=========================================================================================="
"$DIR/scripts/apply-secrets.sh"
helm upgrade grafana grafana-community/grafana \
  --version $VERSION_GRAFANA_HELM \
  --values "$DIR/values.yaml" \
  --namespace grafana \
  --create-namespace \
  --install

echo -e "\n\nInstalling grafana-post"
echo -e "=========================================================================================="
helm upgrade grafana-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace grafana \
  --create-namespace \
  --install
