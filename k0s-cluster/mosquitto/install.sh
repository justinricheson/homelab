#!/bin/bash

: "${K0S_COMPONENT:?Run ./k0s-cluster/install.sh mosquitto}"

VERSION_MOSQUITTO_IMG=2.1.4-alpine # https://hub.docker.com/_/eclipse-mosquitto - curl -s "https://hub.docker.com/v2/repositories/library/eclipse-mosquitto/tags?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+(-alpine)?$' | sort -V | tail -5
VERSION_UTILITY_IMG=1.37.0 # https://hub.docker.com/_/busybox - curl -s "https://hub.docker.com/v2/repositories/library/busybox/tags?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

helm upgrade mosquitto "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag="$VERSION_MOSQUITTO_IMG" \
  --set deployment.utilityImage.tag="$VERSION_UTILITY_IMG" \
  --set-string service.ip="$IP_MQTT" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace mosquitto \
  --create-namespace \
  --install

MOSQUITTO_USERNAME="$(secret_get mqtt-username)"
MOSQUITTO_PASSWORD="$(secret_get mqtt-password)"
case "$MOSQUITTO_USERNAME$MOSQUITTO_PASSWORD" in
  *$'\n'*|*$'\r'*)
    echo "ERROR: Mosquitto credentials must be single-line values." >&2
    exit 1
    ;;
esac
case "$MOSQUITTO_USERNAME" in
  *:*)
    echo "ERROR: Mosquitto username cannot contain a colon." >&2
    exit 1
    ;;
esac
printf '%s:%s\n' "$MOSQUITTO_USERNAME" "$MOSQUITTO_PASSWORD" \
  | k0s_apply_file_secret mosquitto mosquitto-auth passwordfile
unset MOSQUITTO_USERNAME MOSQUITTO_PASSWORD
