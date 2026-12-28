#!/usr/bin/env bash

# Runtime-only secret delivery from KeePassXC to Kubernetes.
# Keep secrets in memory and never enable shell tracing in callers.
set -o pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../keepass.env"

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

# Resolve only opaque IDs here. Credentials stay in KeePass until a service needs them.
k0s_user_access() {
  local access ids id username password seen=""
  access="$(ruby -ryaml -rjson -e '
    config = YAML.safe_load(File.read(ARGV.fetch(0)))
    groups = config.fetch("groups")
    users = config.fetch("users")
    abort "Missing user-01 in users.yaml" unless users.key?("user-01")
    access = {}
    users.each do |id, user|
      abort "Invalid user ID in users.yaml" unless /\Auser-[0-9]{2,}\z/.match?(id)
      access[id] = user.fetch("groups").flat_map do |group|
        groups.fetch(group).fetch("services")
      end.uniq
    end
    puts JSON.generate(access)
  ' "$(dirname "${BASH_SOURCE[0]}")/users.yaml")" || return 1

  # Validate before reconciling accounts. TinyAuth interprets lists and /regex/
  # specially, and Immich treats email addresses as case-insensitive.
  ids="$(jq -er 'keys[]' <<< "$access")" || return 1
  for id in $ids; do
    username="$(k0s_secret_get "$id-username")" || return 1
    password="$(k0s_secret_get "$id-password")" || return 1
    if [[ ! "$username" =~ ^[a-zA-Z0-9_.+-]+$ || -z "$password" || "$password" == *$'\r'* ]]; then
      echo "ERROR: Invalid credentials for $id." >&2
      return 1
    fi
    if printf '%s' "$seen" | grep -Fxi -- "$username" >/dev/null; then
      echo "ERROR: Duplicate login for $id." >&2
      return 1
    fi
    seen+="$username"$'\n'
  done
  printf '%s' "$access"
}
