#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
VERSION_CERT_MGR_HELM=v1.21.3 # https://cert-manager.io - curl -s "https://quay.io/api/v1/repository/jetstack/charts/cert-manager/tag/?onlyActiveTags=true&limit=100" | jq -r '.tags[].name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling cert-manager"
echo -e "=========================================================================================="
helm upgrade cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --version $VERSION_CERT_MGR_HELM \
  --set crds.enabled=true \
  --values "$DIR/values.yaml" \
  --namespace cert-manager \
  --create-namespace \
  --install

echo -e "\n\nInstalling cert-manager-post"
echo -e "=========================================================================================="
helm upgrade cert-manager-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --namespace cert-manager \
  --create-namespace \
  --install
k0s_apply_op_env_secret cert-manager cloudflare-api-token-secret <<'EOF'
api-token={{ op://Homelab/K0s Creds/cloudflare-api-token }}
EOF
