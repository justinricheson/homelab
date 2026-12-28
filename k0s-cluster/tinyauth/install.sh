#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

k0s_apply_basic_auth_secret tinyauth tinyauth-users common-username common-password
USERS_VERSION="$(kubectl get secret tinyauth-users --namespace tinyauth \
  -o jsonpath='{.metadata.resourceVersion}')"

echo -e "\n\nInstalling tinyauth"
echo -e "=========================================================================================="
helm upgrade tinyauth "$DIR" \
  --values "$DIR/values.yaml" \
  --set-string ingress.dnsName="auth.$DOMAIN_HOME" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string deployment.usersVersion="$USERS_VERSION" \
  --namespace tinyauth \
  --create-namespace \
  --install

kubectl rollout status deployment/tinyauth --namespace tinyauth --timeout=180s
