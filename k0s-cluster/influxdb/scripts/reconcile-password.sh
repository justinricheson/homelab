#!/bin/bash
set -euo pipefail

namespace=influxdb
kubectl rollout status statefulset/influxdb-influxdb2 -n "$namespace" --timeout=5m
kubectl wait --for=condition=Ready pod -l app.kubernetes.io/name=influxdb2 \
  -n "$namespace" --timeout=5m
pod="$(kubectl get pod -n "$namespace" -l app.kubernetes.io/name=influxdb2 \
  --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')"
if [[ -z "$pod" ]]; then
  echo "ERROR: Could not find a running InfluxDB pod." >&2
  exit 1
fi

# Prepare all input before starting the CLI so no Secret reader writes to a closed pipe.
payload="$(kubectl get secret influxdb-influxdb2-auth -n "$namespace" -o json | python3 -c '
import base64
import json
import sys

data = json.load(sys.stdin)["data"]
token = base64.b64decode(data["admin-token"], validate=True).decode()
password = base64.b64decode(data["admin-password"], validate=True).decode()
if not token or not password or "\n" in token or "\n" in password:
    raise SystemExit("ERROR: InfluxDB credentials must each be one nonempty line.")
sys.stdout.write(f"{token}\n{password}\n{password}\n")
')"
printf '%s\n' "$payload" | kubectl exec -i -n "$namespace" "$pod" -- sh -c \
  'IFS= read -r INFLUX_TOKEN; export INFLUX_TOKEN; exec influx user password --name admin'
unset payload
echo "Reconciled the internal InfluxDB admin password."
