#!/bin/bash

set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init

k0s_run_installer "$DIR/scripts/apply-users.sh"
USERS_VERSION="$(kubectl get secret tinyauth-users --namespace tinyauth \
  -o jsonpath='{.metadata.resourceVersion}')"

# Keep the issuer signing key stable across pod replacements. Only the client
# secret is copied to Immich by its installer.
OIDC_VERSION="$(kubectl get secret tinyauth-oidc -n tinyauth --ignore-not-found -o jsonpath='{.metadata.resourceVersion}')"
if [[ -z "$OIDC_VERSION" ]]; then
  ruby -ropenssl -rjson -e '
    key = OpenSSL::PKey::RSA.new(3072)
    puts JSON.generate(apiVersion: "v1", kind: "Secret", metadata: {name: "tinyauth-oidc"},
      stringData: {"key.pem" => key.to_pem, "key.pub" => key.public_key.to_pem,
                   "immich" => OpenSSL::Random.random_bytes(32).unpack1("H*")})
  ' | kubectl create -n tinyauth -f -
  OIDC_VERSION="$(kubectl get secret tinyauth-oidc -n tinyauth -o jsonpath='{.metadata.resourceVersion}')"
fi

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
  --set-string deployment.oidcVersion="$OIDC_VERSION" \
  --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string deployment.usersVersion="$USERS_VERSION" \
  --namespace tinyauth \
  --create-namespace \
  --install

kubectl rollout status deployment/tinyauth --namespace tinyauth --timeout=180s
