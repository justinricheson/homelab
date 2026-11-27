#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init

VERSION_MOSQUITTO_IMG=2.1.2-alpine # https://hub.docker.com/_/eclipse-mosquitto - curl -s "https://hub.docker.com/v2/repositories/library/eclipse-mosquitto/tags?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+(-alpine)?$' | sort -V | tail -5
VERSION_UTILITY_IMG=1.37.0 # https://hub.docker.com/_/busybox - curl -s "https://hub.docker.com/v2/repositories/library/busybox/tags?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling mosquitto"
echo -e "=========================================================================================="
helm upgrade mosquitto "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag="$VERSION_MOSQUITTO_IMG" \
  --set deployment.utilityImage.tag="$VERSION_UTILITY_IMG" \
  --namespace mosquitto \
  --create-namespace \
  --install

k0s_apply_op_file_secret mosquitto mosquitto-auth passwordfile <<'EOF'
{{ op://Homelab/K0s Creds/mqtt-username }}:{{ op://Homelab/K0s Creds/mqtt-password }}
EOF
