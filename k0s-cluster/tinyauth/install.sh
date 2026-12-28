#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

# TinyAuth treats commas and /patterns/ in an allow list as special syntax.
if [[ ! "$(k0s_secret_get common-username)" =~ ^[a-zA-Z0-9_.@-]+$ ]]; then
  echo "ERROR: Expected a single literal TinyAuth username." >&2
  exit 1
fi
k0s_apply_env_secret tinyauth tinyauth-admin username common-username
k0s_apply_basic_auth_secret tinyauth tinyauth-users common-username common-password
USERS_VERSION="$(kubectl get secret tinyauth-users --namespace tinyauth \
  -o jsonpath='{.metadata.resourceVersion}')"

# Syncthing requires HTTP Basic credentials. Never forward the common password.
BACKEND_VERSION="$(kubectl get secret syncthing-backend -n tinyauth --ignore-not-found -o jsonpath='{.metadata.resourceVersion}')"
if [[ -z "$BACKEND_VERSION" ]]; then
  password="$(openssl rand -hex 32)"
  printf '%s' "$password" | k0s_apply_file_secret tinyauth syncthing-backend password
  unset password
  BACKEND_VERSION="$(kubectl get secret syncthing-backend -n tinyauth -o jsonpath='{.metadata.resourceVersion}')"
fi

echo -e "\n\nInstalling tinyauth"
echo -e "=========================================================================================="
helm upgrade tinyauth "$DIR" \
  --values "$DIR/values.yaml" \
  --set-string homeDomain="$DOMAIN_HOME" \
  --set-string deployment.backendVersion="$BACKEND_VERSION" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string deployment.usersVersion="$USERS_VERSION" \
  --namespace tinyauth \
  --create-namespace \
  --install

kubectl rollout status deployment/tinyauth --namespace tinyauth --timeout=180s
