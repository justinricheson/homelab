#!/usr/bin/env bash

# Runtime-only secret delivery from KeePassXC to Kubernetes.
# Keep secrets in memory and never enable shell tracing in callers.
set -o pipefail

K0S_KEEPASS_DB="${K0S_KEEPASS_DB:-$HOME/Documents/misc/personal.kdbx}"
K0S_KEEPASS_ENTRY="${K0S_KEEPASS_ENTRY:-Justin/Homelab/K0s Creds}"

k0s_secrets_init() {
  if [[ -n "${K0S_SECRET_NOTES_FD:-}" ]]; then
    if ! K0S_SECRET_NOTES="$(cat <&"$K0S_SECRET_NOTES_FD")"; then
      echo "ERROR: Could not receive KeePassXC notes from the parent installer." >&2
      return 1
    fi
    unset K0S_SECRET_NOTES_FD
  elif [[ "${K0S_SECRETS_READY:-}" == 1 && -n "${K0S_SECRET_NOTES:-}" ]]; then
    return
  else
    if ! command -v keepassxc-cli >/dev/null 2>&1; then
      echo "ERROR: KeePassXC CLI (keepassxc-cli) is required." >&2
      return 1
    fi
    if [[ ! -f "$K0S_KEEPASS_DB" ]]; then
      echo "ERROR: KeePassXC database not found. Set K0S_KEEPASS_DB to its path." >&2
      return 1
    fi
    if [[ ! -t 0 ]]; then
      echo "ERROR: Run this installer from an interactive terminal to unlock KeePassXC." >&2
      return 1
    fi

    echo "Unlock KeePassXC to read the Homelab credentials." >&2
    if ! K0S_SECRET_NOTES="$(keepassxc-cli show --show-protected --attributes Notes \
      "$K0S_KEEPASS_DB" "$K0S_KEEPASS_ENTRY")"; then
      echo "ERROR: Could not read KeePassXC entry $K0S_KEEPASS_ENTRY." >&2
      return 1
    fi
  fi

  if [[ -z "$K0S_SECRET_NOTES" ]]; then
    echo "ERROR: KeePassXC entry notes are empty." >&2
    return 1
  fi
  K0S_SECRETS_READY=1
}

k0s_run_installer() {
  local installer="$1"
  if [[ -z "${K0S_SECRET_NOTES:-}" ]]; then
    echo "ERROR: KeePassXC notes are not loaded." >&2
    return 1
  fi
  K0S_SECRET_NOTES_FD=3 "$installer" 3< <(printf '%s\n' "$K0S_SECRET_NOTES")
}

k0s_secret_get() {
  local wanted="$1" line entry key value result="" matches=0
  if [[ -z "${K0S_SECRET_NOTES:-}" ]]; then
    echo "ERROR: KeePassXC notes are not loaded." >&2
    return 1
  fi

  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ "$line" == "k0s secrets "* ]] || continue
    entry="${line#k0s secrets }"
    [[ "$entry" == *:* ]] || continue
    key="${entry%%:*}"
    value="${entry#*:}"
    [[ "$value" == " "* ]] && value="${value# }"
    if [[ "$key" == "$wanted" ]]; then
      result="$value"
      matches=$((matches + 1))
    fi
  done <<< "$K0S_SECRET_NOTES"

  if [[ "$matches" -eq 0 ]]; then
    echo "ERROR: KeePassXC notes do not contain the k0s secrets key '$wanted'." >&2
    return 1
  fi
  if [[ "$matches" -gt 1 ]]; then
    echo "ERROR: KeePassXC notes contain duplicate k0s secrets key '$wanted'." >&2
    return 1
  fi
  printf '%s' "$result"
}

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
    value="$(k0s_secret_get "$field")" || return 1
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

# Build a Traefik-compatible bcrypt users file without placing the password in argv.
k0s_apply_basic_auth_secret() {
  local namespace="$1" name="$2" username_field="$3" password_field="$4"
  local username password existing_users
  username="$(k0s_secret_get "$username_field")" || return 1
  password="$(k0s_secret_get "$password_field")" || return 1
  case "$username$password" in
    *$'\n'*|*$'\r'*)
      echo "ERROR: BasicAuth credentials must be single-line values." >&2
      return 1
      ;;
  esac
  case "$username" in
    *:*)
      echo "ERROR: BasicAuth username cannot contain a colon." >&2
      return 1
      ;;
  esac
  if ! command -v htpasswd >/dev/null 2>&1; then
    echo "ERROR: htpasswd is required to generate the BasicAuth Secret." >&2
    return 1
  fi
  k0s_ensure_namespace "$namespace"

  if kubectl get secret "$name" --namespace "$namespace" >/dev/null 2>&1; then
    if existing_users="$(kubectl get secret "$name" --namespace "$namespace" \
      -o jsonpath='{.data.users}' | openssl base64 -d -A 2>/dev/null)"; then
      if printf '%s' "$password" \
        | htpasswd -vi <(printf '%s\n' "$existing_users") "$username" >/dev/null 2>&1; then
        echo "Secret $namespace/$name is already current"
        return 0
      fi
    fi
  fi

  printf '%s' "$password" \
    | htpasswd -i -nB "$username" \
    | kubectl create secret generic "$name" --namespace "$namespace" \
        --from-file=users=/dev/stdin --dry-run=client -o yaml \
    | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
  echo "Applied Secret $namespace/$name"
}
