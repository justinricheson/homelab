#!/bin/bash

set -e
set -o pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init
echo -e "\n\nInstalling frigate"
echo -e "=========================================================================================="

VERSION_FRIGATE_HELM=7.8.0 # https://frigate.video - helm search repo blakeblackshear/frigate --versions | grep -v 'alpha\|beta\|rc' | head -5
VERSION_FRIGATE_IMG=0.18.4 # https://frigate.video - curl -s "https://api.github.com/repos/blakeblackshear/frigate/releases/latest" | jq -r '.tag_name' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

helm repo add blakeblackshear https://blakeblackshear.github.io/blakeshome-charts

helm upgrade frigate-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string ingress.dnsName="nvr.$DOMAIN_HOME" \
  --set-string volumes.media.share="$NAS_SHARE_MEDIA_SMB_URI" \
  --namespace frigate \
  --create-namespace \
  --install

k0s_apply_env_secret frigate nas-readwrite-auth \
  username nas-readwrite-username \
  password nas-readwrite-password

k0s_apply_env_secret frigate frigate-mqtt-auth \
  FRIGATE_MQTT_USER mqtt-username \
  FRIGATE_MQTT_PASSWORD mqtt-password

helm upgrade frigate blakeblackshear/frigate \
  --version $VERSION_FRIGATE_HELM \
  --values "$DIR/values.yaml" \
  --set image.tag=$VERSION_FRIGATE_IMG \
  --set-string "extraInitContainers[0].image=ghcr.io/blakeblackshear/frigate:$VERSION_FRIGATE_IMG" \
  --namespace frigate \
  --create-namespace \
  --install

kubectl rollout status --namespace frigate deployment/frigate --timeout=5m

helm upgrade frigate-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace frigate \
  --create-namespace \
  --install
