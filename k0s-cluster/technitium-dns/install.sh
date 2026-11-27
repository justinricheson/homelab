#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
k0s_apply_op_env_secret technitium-dns technitium-dns-auth <<'EOF'
username={{ op://Homelab/K0s Creds/common-username }}
current-password={{ op://Homelab/K0s Creds/common-password }}
new-password={{ op://Homelab/K0s Creds/common-password }}
EOF

VERSION_TECHNITIUM_IMG=15.6.2        # https://technitium.com/dns                            - curl -s "https://hub.docker.com/v2/repositories/technitium/dns-server/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5
VERSION_TECHNITIUM_CONFIG_IMG=v3.1.0 # https://github.com/ashtonian/technitium-configurator  - curl -s "https://api.github.com/repos/ashtonian/technitium-configurator/tags" | jq -r '.[].name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling technitium-dns"
echo -e "=========================================================================================="
helm upgrade technitium-dns "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_TECHNITIUM_IMG \
  --namespace technitium-dns \
  --create-namespace \
  --install

echo -e "\n\nInstalling technitium-dns-post"
echo -e "=========================================================================================="
helm upgrade technitium-dns-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set job.image.tag=$VERSION_TECHNITIUM_CONFIG_IMG \
  --namespace technitium-dns \
  --create-namespace \
  --install
