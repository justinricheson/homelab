#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_TRAEFIK_HELM=42.1.3 # https://traefik.io - helm search repo traefik/traefik --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add traefik https://traefik.github.io/charts

echo -e "\n\nInstalling traefik-prep"
echo -e "=========================================================================================="
helm upgrade traefik-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string dnsName="$DOMAIN_HOME" \
  --namespace traefik \
  --create-namespace \
  --install
k0s_apply_basic_auth_secret traefik traefik-auth-secret common-username common-password

echo -e "\n\nInstalling traefik"
echo -e "=========================================================================================="
helm upgrade traefik traefik/traefik \
  --version $VERSION_TRAEFIK_HELM \
  --values "$DIR/values.yaml" \
  --set-string service.loadBalancerIP="$IP_PROXY" \
  --set-string ingressRoute.dashboard.matchRule="Host(\`$DOMAIN_HOME\`)" \
  --namespace traefik \
  --create-namespace \
  --install
# Uncomment to reinstall crds. Check https://github.com/traefik/traefik-helm-chart for the current version
#kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.5.1/standard-install.yaml

echo -e "\n\nInstalling traefik-post"
echo -e "=========================================================================================="
helm upgrade traefik-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string "uis[0].service.host=$IP_NAS" \
  --set-string "uis[1].service.host=$IP_CAM_GARAGE" \
  --set-string "uis[2].service.host=$IP_CAM_DOORBELL" \
  --namespace traefik \
  --create-namespace \
  --install
