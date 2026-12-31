#!/bin/bash

: "${K0S_COMPONENT:?Run ./k0s-cluster/install.sh zigbee2mqtt}"

k0s_apply_env_secret zigbee2mqtt zigbee2mqtt-mqtt-auth \
  username mqtt-username \
  password mqtt-password

VERSION_ZIGBEE2MQTT_IMG=2.14.4 # https://www.zigbee2mqtt.io - curl -s "https://hub.docker.com/v2/repositories/koenkk/zigbee2mqtt/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

helm upgrade zigbee2mqtt "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_ZIGBEE2MQTT_IMG \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string timeZone="$TIMEZONE" \
  --set-string mqtt.server="$MQTT_URI" \
  --namespace zigbee2mqtt \
  --create-namespace \
  --install
