#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../scripts/secrets.sh"
k0s_secrets_init
k0s_apply_env_secret go2rtc go2rtc-camera-credentials \
  CAMERA_USERNAME camera-username \
  CAMERA_PASSWORD camera-password

VERSION_GO2RTC_IMG=1.9.14 # https://github.com/AlexxIT/go2rtc - curl -s "https://hub.docker.com/v2/repositories/alexxit/go2rtc/tags/?page_size=100" | jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -5

echo -e "\n\nInstalling go2rtc"
echo -e "=========================================================================================="
helm upgrade go2rtc "$DIR" \
  --values "$DIR/values.yaml" \
  --set deployment.image.tag=$VERSION_GO2RTC_IMG \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string config.cams.doorbell.ip="$IP_CAM_DOORBELL" \
  --set-string config.cams.garage.ip="$IP_CAM_GARAGE" \
  --namespace go2rtc \
  --create-namespace \
  --install

k0s_apply_basic_auth_secret go2rtc go2rtc-auth-secret common-username common-password
