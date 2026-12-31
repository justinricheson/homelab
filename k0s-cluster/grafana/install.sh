#!/bin/bash

: "${K0S_COMPONENT:?Run ./k0s-cluster/install.sh grafana}"

SERVICE_USER=user-01

VERSION_GRAFANA_HELM=15.0.0 # https://github.com/grafana-community/helm-charts - helm search repo grafana-community/grafana --versions | head -5

helm repo add grafana-community https://grafana-community.github.io/helm-charts

helm upgrade grafana-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string ingress.dnsName="grafana.$DOMAIN_HOME" \
  --namespace grafana \
  --create-namespace \
  --install

k0s_apply_env_secret grafana grafana-secrets \
  admin-user "${SERVICE_USER}-username" \
  admin-password "${SERVICE_USER}-password" \
  current-password "${SERVICE_USER}-password-old" \
  new-password "${SERVICE_USER}-password"

"$DIR/scripts/apply-secrets.sh"
helm upgrade grafana grafana-community/grafana \
  --version $VERSION_GRAFANA_HELM \
  --values "$DIR/values.yaml" \
  --namespace grafana \
  --create-namespace \
  --install

helm upgrade grafana-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace grafana \
  --create-namespace \
  --install
