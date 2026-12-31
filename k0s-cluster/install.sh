#!/bin/bash

set -e

export KUBECONFIG="$HOME/.kube/config"
DIR="$(cd "$(dirname "$0")" && pwd)"

DEFAULT_COMPONENTS=(
  metallb
  cert-manager
  traefik
  longhorn
  authelia
  technitium-dns
  mosquitto
  influxdb
  telegraf
  grafana
  zigbee2mqtt
  go2rtc
  frigate
  home-assistant
  tailscale
  immich
  immichframe
  restic
  syncthing
  device-backups
)

if [[ "$#" -gt 0 ]]; then
  COMPONENTS=("$@")
else
  COMPONENTS=("${DEFAULT_COMPONENTS[@]}")
fi

for component in "${COMPONENTS[@]}"; do
  if [[ ! "$component" =~ ^[a-z0-9][a-z0-9-]*$ || ! -f "$DIR/$component/install.sh" ]]; then
    echo "ERROR: Unknown component '$component'." >&2
    echo "Valid components: ${DEFAULT_COMPONENTS[*]}" >&2
    exit 2
  fi
done

source "$DIR/secrets.sh"
k0s_secrets_init

"$DIR/_cluster/scripts/tag-nodes.sh"

helm repo update

for component in "${COMPONENTS[@]}"; do
  echo
  echo "Installing $component"
  k0s_run_installer "$DIR/$component/install.sh"
done
