#!/bin/bash

set -e -o pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init
echo -e "\n\nInstalling influxdb"
echo -e "=========================================================================================="
VERSION_INFLUXDB_HELM=2.1.2 # https://www.influxdata.com/products/influxdb - helm search repo influxdata/influxdb2 --versions | grep -v 'alpha\|beta\|rc' | head -5
VERSION_INFLUXDB_IMG=2.10.3-alpine # https://hub.docker.com/_/influxdb - curl -s "https://hub.docker.com/v2/repositories/library/influxdb/tags?page_size=100" | jq -r '.results[].name' | grep -E '^2\.[0-9]+\.[0-9]+-alpine$' | sort -V | tail -5

helm repo add influxdata https://helm.influxdata.com

token="$(k0s_secret_get influxdb-admin-token)"
if [[ -z "$token" || "$token" == *$'\n'* || "$token" == *$'\r'* ]]; then
  echo "ERROR: influxdb-admin-token must be one nonempty line." >&2
  exit 1
fi
password="$(printf '%s' "$token" | python3 -c 'import base64, hashlib, hmac, sys; key = sys.stdin.buffer.read(); print(base64.urlsafe_b64encode(hmac.new(key, b"homelab-influxdb-admin-password-v1", hashlib.sha256).digest()).decode().rstrip("="))')"
printf 'admin-password=%s\nadmin-token=%s\n' "$password" "$token" \
  | kubectl create secret generic influxdb-influxdb2-auth -n influxdb \
      --from-env-file=/dev/stdin --dry-run=client -o yaml \
  | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
unset token password
echo "Applied Secret influxdb/influxdb-influxdb2-auth"

helm upgrade influxdb influxdata/influxdb2 \
  --version $VERSION_INFLUXDB_HELM \
  --set image.tag="$VERSION_INFLUXDB_IMG" \
  --values "$DIR/values.yaml" \
  --namespace influxdb \
  --create-namespace \
  --install

"$DIR/scripts/reconcile-password.sh"
