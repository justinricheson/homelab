#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user device-backups)"

VERSION_DEVICE_BACKUPS_PYTHON_IMG=3.15.3-slim-bookworm # https://hub.docker.com/_/python/tags?name=slim-bookworm
VERSION_DEVICE_BACKUPS_MOSQUITTO_IMG=2.1.4-alpine # https://hub.docker.com/_/eclipse-mosquitto/tags

k0s_apply_env_secret device-backups nas-readwrite-auth \
  username nas-readwrite-username \
  password nas-readwrite-password
k0s_apply_env_secret device-backups udm-se-auth \
  username "${SERVICE_USER}-username" \
  password "${SERVICE_USER}-password"
k0s_apply_env_secret device-backups garage-camera-auth \
  username "${SERVICE_USER}-username" \
  password "${SERVICE_USER}-password"

echo -e "\n\nInstalling device-backups"
echo -e "=========================================================================================="
helm upgrade device-backups "$DIR" \
  --values "$DIR/values.yaml" \
  --set backup.image.tag="$VERSION_DEVICE_BACKUPS_PYTHON_IMG" \
  --set backup.mqtt.image.tag="$VERSION_DEVICE_BACKUPS_MOSQUITTO_IMG" \
  --set-string backup.timeZone="$TIMEZONE" \
  --set-string backup.mqtt.host="$MQTT_HOST" \
  --set backup.mqtt.port="$MQTT_PORT" \
  --set-string devices.udm-se.values.host="$IP_GATEWAY" \
  --set-string devices.cam-garage.values.host="$IP_CAM_GARAGE" \
  --set-string nas.share="$NAS_SHARE_BACKUP_SMB_URI" \
  --namespace device-backups \
  --create-namespace \
  --install
