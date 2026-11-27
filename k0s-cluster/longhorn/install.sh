#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_LONGHORN_HELM=1.13.0 # https://longhorn.io - helm search repo longhorn --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add longhorn https://charts.longhorn.io

echo -e "\n\nInstalling longhorn-prep"
echo -e "=========================================================================================="
helm upgrade longhorn-prep "$DIR/prep" \
  --reset-values \
  --values "$DIR/prep/values.yaml" \
  --namespace longhorn-system \
  --create-namespace \
  --install
k0s_apply_op_env_secret longhorn-system cifs-secret <<'EOF'
CIFS_USERNAME={{ op://Homelab/K0s Creds/cifs-username }}
CIFS_PASSWORD={{ op://Homelab/K0s Creds/cifs-password }}
EOF

echo -e "\n\nInstalling longhorn"
echo -e "=========================================================================================="
helm upgrade longhorn longhorn/longhorn \
  --version $VERSION_LONGHORN_HELM \
  --values "$DIR/values.yaml" \
  --namespace longhorn-system \
  --create-namespace \
  --install
"$DIR/scripts/tag-longhorn.sh"

echo -e "\n\nInstalling longhorn-post"
echo -e "=========================================================================================="
helm upgrade longhorn-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --namespace longhorn-system \
  --create-namespace \
  --install
k0s_apply_basic_auth_secret longhorn-system longhorn-ui-auth-secret common-username common-password
