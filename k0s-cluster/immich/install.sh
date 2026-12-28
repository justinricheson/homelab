#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user immich-db)"

VERSION_IMMICH_HELM=0.14.0 # https://github.com/immich-app/immich-charts/releases
VERSION_IMMICH_IMG=v4.0.0  # https://github.com/immich-app/immich/releases

OIDC_SECRET="$(kubectl get secret tinyauth-oidc -n tinyauth -o jsonpath='{.data.immich}' | openssl base64 -d -A)"
if [[ -z "$OIDC_SECRET" ]]; then
  echo "ERROR: Install TinyAuth first to provision the Immich OIDC client." >&2
  exit 1
fi
printf '%s' "$OIDC_SECRET" | k0s_apply_file_secret immich immich-oidc client-secret
unset OIDC_SECRET
OIDC_VERSION="$(kubectl get secret immich-oidc -n immich -o jsonpath='{.metadata.resourceVersion}')"

k0s_apply_env_secret immich immich-db-auth \
  username "${SERVICE_USER}-username" \
  password "${SERVICE_USER}-password"
k0s_apply_env_secret immich nas-readonly-auth \
  username nas-readonly-username \
  password nas-readonly-password
k0s_apply_env_secret immich nas-readwrite-auth \
  username nas-readwrite-username \
  password nas-readwrite-password

echo -e "\n\nInstalling immich-prep"
echo -e "=========================================================================================="
helm upgrade immich-prep "$DIR/prep" \
  --values "$DIR/prep/values.yaml" \
  --set-string nas.share="$NAS_SHARE_BACKUP_SMB_URI" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --namespace immich \
  --create-namespace \
  --install

k0s_run_installer "$DIR/scripts/reconcile-db-user.sh"

IMMICH_SERVER_EXISTS=0
if kubectl get deployment immich-server --namespace immich >/dev/null 2>&1; then
  IMMICH_SERVER_EXISTS=1
fi

echo -e "\n\nInstalling immich"
echo -e "=========================================================================================="
HELM_DOCKER_CONFIG="$(mktemp -d)"
trap 'rm -rf "$HELM_DOCKER_CONFIG"' EXIT
DOCKER_CONFIG="$HELM_DOCKER_CONFIG" helm upgrade immich oci://ghcr.io/immich-app/immich-charts/immich \
  --version "$VERSION_IMMICH_HELM" \
  --values "$DIR/values.yaml" \
  --set-string controllers.main.containers.main.image.tag="$VERSION_IMMICH_IMG" \
  --set-string immich.configuration.oauth.issuerUrl="https://auth.$DOMAIN_HOME" \
  --set-string "server.defaultPodOptions.hostAliases[0].ip=$IP_PROXY" \
  --set-string "server.defaultPodOptions.hostAliases[0].hostnames[0]=auth.$DOMAIN_HOME" \
  --set-string "server.defaultPodOptions.annotations.oidc-version=$OIDC_VERSION" \
  --set-string "server.ingress.main.hosts[0].host=photos.$DOMAIN_HOME" \
  --set-string "server.ingress.main.tls[0].hosts[0]=photos.$DOMAIN_HOME" \
  --namespace immich \
  --create-namespace \
  --install

# Secret values do not change Helm's pod template. The Secret resource version
# triggers a server rollout only when its credentials change.
if [[ "$IMMICH_SERVER_EXISTS" -eq 1 ]]; then
  DB_SECRET_VERSION="$(kubectl get secret immich-db-auth --namespace immich \
    -o jsonpath='{.metadata.resourceVersion}')"
  kubectl patch deployment immich-server --namespace immich --type=merge \
    -p "{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"homelab.justinricheson.com/immich-db-secret-version\":\"$DB_SECRET_VERSION\"}}}}}" \
    >/dev/null
fi
kubectl rollout status deployment/immich-server --namespace immich --timeout=300s
