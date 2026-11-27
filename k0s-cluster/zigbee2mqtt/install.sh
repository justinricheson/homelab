#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
k0s_apply_op_env_secret zigbee2mqtt zigbee2mqtt-mqtt-auth <<'EOF'
username={{ op://Homelab/K0s Creds/mqtt-username }}
password={{ op://Homelab/K0s Creds/mqtt-password }}
EOF

VERSION_ZIGBEE2MQTT_IMG=2.14.2 # https://www.zigbee2mqtt.io - curl -s "https://hub.docker.com/v2/repositories/koenkk/zigbee2mqtt/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling zigbee2mqtt"
echo -e "=========================================================================================="
helm upgrade zigbee2mqtt "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_ZIGBEE2MQTT_IMG \
  --namespace zigbee2mqtt \
  --create-namespace \
  --install

k0s_apply_basic_auth_secret zigbee2mqtt zigbee2mqtt-auth-secret common-username common-password
