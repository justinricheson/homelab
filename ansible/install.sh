#!/usr/bin/env bash
# Run the requested playbook from the Ansible directory.
set -eo pipefail
cd "$(dirname "$0")"

if [[ ! -x .venv/bin/ansible-playbook ]]; then
  echo "Set up the Ansible virtual environment first (see ansible/README.md)." >&2
  exit 1
fi

source ../k0s-cluster/cluster-params.sh
export IP_GATEWAY IP_DNS IP_PROXY DOMAIN_HOME TIMEZONE
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# Secret-consuming plays opt in explicitly. Never export the full notes.
if [[ "${1:-}" == --with-k0s-secrets ]]; then
  shift
  set +x
  source ../common/secrets.sh
  secrets_init
  K0S_ENCRYPTION_KEY="$(secret_get kubernetes-encryption-key)"
  secrets_clear
  export K0S_ENCRYPTION_KEY
elif [[ "${1:-}" == --with-dns-secrets ]]; then
  shift
  set +x
  source ../common/secrets.sh
  secrets_init
  DNS_ADMIN_USER="$(secret_get user-01-username)"
  DNS_ADMIN_PASSWORD="$(secret_get user-01-password)"
  DNS_OIDC_SECRET="$(secret_get authelia-oidc-secret)"
  secrets_clear
  export DNS_ADMIN_USER DNS_ADMIN_PASSWORD DNS_OIDC_SECRET
fi

exec .venv/bin/ansible-playbook "$@"
