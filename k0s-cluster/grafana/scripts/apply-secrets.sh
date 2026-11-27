#!/bin/bash
set -e

kubectl get secret influxdb-influxdb2-auth -n influxdb -o json \
  | jq '{apiVersion, kind, metadata: {name: "influxdb-influxdb2-auth", namespace: "grafana"}, type, data: {"admin-token": .data["admin-token"]}}' \
  | kubectl apply -f -
