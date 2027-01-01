#!/bin/bash

set -eo pipefail

export KUBECONFIG="$HOME/.kube/config"
CLUSTER_DIR="$(cd "$(dirname "$0")" && pwd)"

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

needs_secrets=false
for component in "${COMPONENTS[@]}"; do
  if [[ ! "$component" =~ ^[a-z0-9][a-z0-9-]*$ || ! -f "$CLUSTER_DIR/$component/install.sh" ]]; then
    echo "ERROR: Unknown component '$component'." >&2
    echo "Valid components: ${DEFAULT_COMPONENTS[*]}" >&2
    exit 2
  fi
  case "$component" in
    metallb|traefik|telegraf) ;;
    *) needs_secrets=true ;;
  esac
done

source "$CLUSTER_DIR/cluster-params.sh"
source "$CLUSTER_DIR/secrets.sh"
if [[ "$needs_secrets" == true ]]; then
  source "$CLUSTER_DIR/../common/secrets.sh"
  secrets_init
fi

# Label nodes for workloads with hardware requirements.
kubectl label nodes bl1 intel-gpu=true
kubectl label nodes pi2 zigbee-coordinator=true

helm repo update

for K0S_COMPONENT in "${COMPONENTS[@]}"; do
  printf '\n\nInstalling %s\n' "$K0S_COMPONENT"
  echo "=========================================================================================="
  # Inherit the shared configuration, but isolate each installer's variables and traps.
  (
    set --
    DIR="$CLUSTER_DIR/$K0S_COMPONENT"
    source "$DIR/install.sh"
  )
done
