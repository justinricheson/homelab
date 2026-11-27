#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
k0s_apply_op_env_secret tailscale tailscale-auth <<'EOF'
authkey={{ op://Homelab/K0s Creds/tailscale-auth-key }}
EOF

VERSION_TAILSCALE_IMG=v1.104.2 # https://tailscale.com - curl -s "https://hub.docker.com/v2/repositories/tailscale/tailscale/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling tailscale"
echo -e "=========================================================================================="
helm upgrade tailscale "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_TAILSCALE_IMG \
  --namespace tailscale \
  --create-namespace \
  --install
