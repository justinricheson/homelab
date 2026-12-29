#!/bin/bash
set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
source "$DIR/../secrets.sh"
k0s_secrets_init
echo -e "\n\nInstalling authelia"
echo -e "=========================================================================================="
k0s_ensure_namespace authelia

# KeePass holds the database encryption seed for disaster recovery. The OIDC
# signing key is stable across normal installs; losing it invalidates sessions.
identity_seed="$(k0s_secret_get authelia-identity-seed)"
if ! kubectl get secret authelia-oidc-key -n authelia >/dev/null 2>&1; then
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 2>/dev/null \
    | k0s_apply_file_secret authelia authelia-oidc-key key.pem
fi
signing_key="$(kubectl get secret authelia-oidc-key -n authelia -o jsonpath='{.data.key\.pem}')"
if [[ -z "$signing_key" ]]; then
  echo "ERROR: Authelia OIDC signing key Secret has no key.pem." >&2
  exit 1
fi
oidc_secret="$(k0s_secret_get authelia-oidc-secret)"
[[ -n "$oidc_secret" ]]
printf '%s\n%s\n%s\n' "$identity_seed" "$signing_key" "$oidc_secret" \
  | python3 "$DIR/scripts/render-config.py" "$DIR/files/configuration.yml" "$DOMAIN_HOME" \
  | k0s_apply_file_secret authelia authelia-settings configuration.yml
unset identity_seed signing_key oidc_secret

k0s_run_installer "$DIR/scripts/apply-users.sh"
helm upgrade authelia "$DIR" --install -n authelia \
  --set-string homeDomain="$DOMAIN_HOME" --set-string cert.dnsName="$DOMAIN_WILDCARD" \
  --set-string configVersion="$(kubectl -n authelia get secret authelia-settings -o jsonpath='{.metadata.resourceVersion}')" \
  --set-string usersVersion="$(kubectl -n authelia get secret authelia-users -o jsonpath='{.metadata.resourceVersion}')"
kubectl rollout status -n authelia deployment/authelia --timeout=180s
