#!/usr/bin/env bash

# Runtime-only secret delivery from 1Password to Kubernetes.
# Keep this file free of secret values and never enable shell tracing in callers.
set -o pipefail

K0S_OP_VAULT="${K0S_OP_VAULT:-Homelab}"
K0S_OP_ITEM="${K0S_OP_ITEM:-K0s Creds}"

k0s_secrets_init() {
  if [[ "${K0S_SECRETS_READY:-}" == 1 ]]; then
    return
  fi
  if ! command -v op >/dev/null 2>&1; then
    echo "ERROR: 1Password CLI (op) is required. Install it and enable the 1Password app integration." >&2
    return 1
  fi
  if [[ ! -t 0 ]]; then
    echo "ERROR: Run this installer from an interactive terminal so 1Password can authenticate." >&2
    return 1
  fi

  export OP_BIOMETRIC_UNLOCK_ENABLED=true
  echo "Authenticating with 1Password. Approve the prompt in the 1Password app if requested." >&2
  op vault get "$K0S_OP_VAULT" >/dev/null
  export K0S_SECRETS_READY=1
}

k0s_secret_ref() {
  printf 'op://%s/%s/%s' "$K0S_OP_VAULT" "$K0S_OP_ITEM" "$1"
}

k0s_ensure_namespace() {
  kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}

# Read an `op inject` template from stdin, create a Secret from its env-file
# output, and send the generated manifest straight to the API server.
k0s_apply_op_env_secret() {
  local namespace="$1" name="$2"
  local template
  template="$(cat)"
  k0s_ensure_namespace "$namespace"
  printf '%s\n' "$template" | op inject \
    | kubectl create secret generic "$name" --namespace "$namespace" \
        --from-env-file=/dev/stdin --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}

# As above, but the entire injected input is stored as one Secret data key.
k0s_apply_op_file_secret() {
  local namespace="$1" name="$2" key="$3"
  local template
  template="$(cat)"
  k0s_ensure_namespace "$namespace"
  printf '%s\n' "$template" | op inject \
    | kubectl create secret generic "$name" --namespace "$namespace" \
        --from-file="$key=/dev/stdin" --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}

# Build a Traefik-compatible bcrypt users file without putting the password in
# an argv, environment variable, temporary file, or Helm release.
k0s_apply_basic_auth_secret() {
  local namespace="$1" name="$2" username_field="$3" password_field="$4"
  local username username_ref password_ref existing_users
  username_ref="$(k0s_secret_ref "$username_field")"
  password_ref="$(k0s_secret_ref "$password_field")"
  username="$(op read "$username_ref")"
  if ! command -v htpasswd >/dev/null 2>&1; then
    echo "ERROR: htpasswd is required to generate the BasicAuth Secret." >&2
    return 1
  fi
  k0s_ensure_namespace "$namespace"

  if kubectl get secret "$name" --namespace "$namespace" >/dev/null 2>&1; then
    if existing_users="$(kubectl get secret "$name" --namespace "$namespace" \
      -o jsonpath='{.data.users}' | openssl base64 -d -A 2>/dev/null)"; then
      if op read "$password_ref" | tr -d '\r\n' \
        | htpasswd -vi <(printf '%s\n' "$existing_users") "$username" >/dev/null 2>&1; then
        echo "Secret $namespace/$name is already current"
        return 0
      fi
    fi
  fi

  op read "$password_ref" \
    | htpasswd -i -nB "$username" \
    | kubectl create secret generic "$name" --namespace "$namespace" \
        --from-file=users=/dev/stdin --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}
