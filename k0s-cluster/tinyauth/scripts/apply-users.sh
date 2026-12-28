#!/bin/bash
set -eo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../users.sh"
k0s_secrets_init

access="$(k0s_user_access)"
ids="$(jq -er 'keys[]' <<< "$access")"
k0s_ensure_namespace tinyauth
previous="$(kubectl get secret tinyauth-users -n tinyauth --ignore-not-found \
  -o jsonpath='{.data.users}' | openssl base64 -d -A)"

# Retain unchanged hashes so a normal reinstall preserves in-memory sessions.
users=""
for id in $ids; do
  username="$(k0s_secret_get "$id-username")"
  password="$(k0s_secret_get "$id-password")"
  hash=""
  while IFS=: read -r old_name old_hash; do
    if [[ "$old_name" == "$username" ]]; then
      hash="$old_hash"
      break
    fi
  done <<< "$previous"
  # macOS htpasswd rejects the pipe created by process substitution.
  if [[ -z "$hash" ]] || ! printf '%s' "$password" \
    | htpasswd -vi /dev/fd/3 user 3<<<"user:$hash" >/dev/null 2>&1; then
    line="$(printf '%s' "$password" | htpasswd -inB -C 12 user)"
    hash="${line#*:}"
  fi
  users+="$id:$username:$hash"$'\n'
done
unset password

# Keep the users file and the per-service allow lists in one versioned Secret.
printf '%s' "$users" | jq -Rs --argjson access "$access" '
  [split("\n")[] | select(length > 0) | split(":")] as $rows |
  ($rows | map(.[1] + ":" + .[2]) | join("\n")) as $users |
  [$rows[] as [$id, $name] | ($access[$id] | keys[]) | {service: ., name: $name}] |
  group_by(.service) | map({key: ("allow-" + .[0].service), value: (map(.name) | join(",") | @base64)}) |
  {apiVersion:"v1", kind:"Secret", metadata:{name:"tinyauth-users", namespace:"tinyauth"},
   type:"Opaque", data:(from_entries + {users: ($users | @base64)})}
' | kubectl apply --server-side --field-manager=homelab-secrets -f - >/dev/null
echo "Applied Secret tinyauth/tinyauth-users"
