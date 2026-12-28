#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user influxdb)"
NAMESPACE="influxdb"
INFLUX_USERNAME="$(k0s_secret_get "${SERVICE_USER}-username")"
INFLUX_PASSWORD="$(k0s_secret_get "${SERVICE_USER}-password")"

kubectl rollout status statefulset/influxdb-influxdb2 -n "$NAMESPACE" --timeout=5m
kubectl wait --for=condition=Ready pod -l app.kubernetes.io/name=influxdb2 \
  -n "$NAMESPACE" --timeout=5m
POD=$(kubectl get pod -n "$NAMESPACE" -l app.kubernetes.io/name=influxdb2 \
  --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')

if [ -z "$POD" ]; then
  echo "Could not find InfluxDB pod. Labels in namespace '$NAMESPACE':"
  kubectl get pods -n "$NAMESPACE" --show-labels
  exit 1
fi

echo "Setting InfluxDB user password..."
with_admin_token() {
  {
    kubectl get secret influxdb-influxdb2-auth -n "$NAMESPACE" -o jsonpath='{.data.admin-token}' \
      | openssl base64 -d -A
    printf '\n'
  } | kubectl exec -i -n "$NAMESPACE" "$POD" -- sh -c 'IFS= read -r INFLUX_TOKEN; export INFLUX_TOKEN; exec "$@"' sh "$@"
}

if with_admin_token influx user list | awk '{print $2}' | grep -Fxq "$INFLUX_USERNAME"; then
  echo "InfluxDB user exists."
else
  echo "Creating InfluxDB user..."
  with_admin_token influx user create --name "$INFLUX_USERNAME"
fi

{
  kubectl get secret influxdb-influxdb2-auth -n "$NAMESPACE" -o jsonpath='{.data.admin-token}' | openssl base64 -d -A
  printf '\n'
  printf '%s\n%s\n' "$INFLUX_PASSWORD" "$INFLUX_PASSWORD"
} | kubectl exec -i -n "$NAMESPACE" "$POD" -- sh -c 'IFS= read -r INFLUX_TOKEN; export INFLUX_TOKEN; exec influx user password --name "$1"' sh "$INFLUX_USERNAME"
