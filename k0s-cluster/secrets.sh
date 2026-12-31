#!/usr/bin/env bash

# Runtime-only secret delivery from KeePassXC to Kubernetes.
# Keep secrets in memory and never enable shell tracing in callers.
k0s_ensure_namespace() {
  kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}

# Apply an env-style Kubernetes Secret using pairs of Kubernetes key and KeePass field.
k0s_apply_env_secret() {
  local namespace="$1" name="$2" env_key field value payload=""
  shift 2
  if [[ "$#" -eq 0 || $(( $# % 2 )) -ne 0 ]]; then
    echo "ERROR: Secret $namespace/$name requires key/field pairs." >&2
    return 1
  fi
  while [[ "$#" -gt 0 ]]; do
    env_key="$1"
    field="$2"
    shift 2
    if [[ ! "$env_key" =~ ^[A-Za-z0-9._-]+$ ]]; then
      echo "ERROR: Invalid data key '$env_key' for Secret $namespace/$name." >&2
      return 1
    fi
    value="$(secret_get "$field")" || return 1
    case "$value" in
      *$'\n'*|*$'\r'*)
        echo "ERROR: KeePassXC field '$field' must be a single line for Secret $namespace/$name." >&2
        return 1
        ;;
    esac
    payload+="$env_key=$value"$'\n'
  done
  k0s_ensure_namespace "$namespace"
  printf '%s' "$payload" | kubectl create secret generic "$name" --namespace "$namespace" \
      --from-env-file=/dev/stdin --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}
k0s_apply_file_secret() {
  local namespace="$1" name="$2" data_key="$3"
  if [[ ! "$data_key" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "ERROR: Invalid data key '$data_key' for Secret $namespace/$name." >&2
    return 1
  fi
  k0s_ensure_namespace "$namespace"
  kubectl create secret generic "$name" --namespace "$namespace" \
      --from-file="$data_key=/dev/stdin" --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}
