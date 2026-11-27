#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../../scripts/secrets.sh"
k0s_secrets_init
NAMESPACE="influxdb"
INFLUX_USERNAME="$(op read "$(k0s_secret_ref common-username)")"

POD=$(kubectl get pod -n "$NAMESPACE" -l app.kubernetes.io/name=influxdb2 -o jsonpath='{.items[0].metadata.name}')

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
  op read "$(k0s_secret_ref common-password)" | tr -d '\r\n'
  printf '\n'
  op read "$(k0s_secret_ref common-password)" | tr -d '\r\n'
  printf '\n'
} | kubectl exec -i -n "$NAMESPACE" "$POD" -- sh -c 'IFS= read -r INFLUX_TOKEN; export INFLUX_TOKEN; exec influx user password --name "$1"' sh "$INFLUX_USERNAME"
