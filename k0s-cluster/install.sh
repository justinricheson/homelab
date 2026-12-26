#!/bin/bash

set -e

export KUBECONFIG="$HOME/.kube/config"
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/scripts/secrets.sh"
k0s_secrets_init

"$DIR/_cluster/scripts/tag-nodes.sh"

helm repo update

k0s_run_installer "$DIR/kyverno/install.sh"

k0s_run_installer "$DIR/metallb/install.sh"

k0s_run_installer "$DIR/cert-manager/install.sh"

k0s_run_installer "$DIR/traefik/install.sh"

k0s_run_installer "$DIR/longhorn/install.sh"

k0s_run_installer "$DIR/technitium-dns/install.sh"

k0s_run_installer "$DIR/mosquitto/install.sh"

k0s_run_installer "$DIR/influxdb/install.sh"

k0s_run_installer "$DIR/telegraf/install.sh"

k0s_run_installer "$DIR/grafana/install.sh"

k0s_run_installer "$DIR/zigbee2mqtt/install.sh"

k0s_run_installer "$DIR/go2rtc/install.sh"

k0s_run_installer "$DIR/frigate/install.sh"

k0s_run_installer "$DIR/home-assistant/install.sh"

k0s_run_installer "$DIR/tailscale/install.sh"

k0s_run_installer "$DIR/immich/install.sh"

k0s_run_installer "$DIR/immichframe/install.sh"

k0s_run_installer "$DIR/restic/install.sh"

k0s_run_installer "$DIR/syncthing/install.sh"

k0s_run_installer "$DIR/device-backups/install.sh"
