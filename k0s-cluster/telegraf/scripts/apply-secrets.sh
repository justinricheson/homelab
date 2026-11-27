#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../scripts/secrets.sh"
k0s_ensure_namespace telegraf

kubectl get secret influxdb-influxdb2-auth -n influxdb -o json \
  | jq '{apiVersion, kind, metadata: {name: "telegraf-secrets", namespace: "telegraf"}, type, data: {INFLUX_TOKEN: .data["admin-token"]}}' \
  | kubectl apply -f -
