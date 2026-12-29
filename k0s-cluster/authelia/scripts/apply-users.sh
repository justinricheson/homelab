#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../secrets.sh"
source "$DIR/../../cluster-params.sh"
k0s_secrets_init
k0s_ensure_namespace authelia

# Fill the Authelia user records from KeePass without storing credentials in Git.
access="$(jq -ce '.users | with_entries(.value = .value.groups)' "$DIR/../files/users.json")"
previous="$(kubectl get secret authelia-users -n authelia --ignore-not-found -o jsonpath='{.data.users\.json}' | openssl base64 -d -A)"
users='{}'
for id in $(jq -r 'keys[]' <<< "$access"); do
  name="$(k0s_secret_get "$id-username")"
  password="$(k0s_secret_get "$id-password")"
  hash="$(jq -r --arg n "$name" '.users[$n].password // empty' <<< "$previous")"
  if [[ -z "$hash" ]] || ! printf '%s' "$password" | htpasswd -vi /dev/fd/3 user 3<<<"user:$hash" >/dev/null 2>&1; then
    line="$(printf '%s' "$password" | htpasswd -inB -C 12 user)"
    hash="${line#*:}"
  fi
  service_groups="$(jq -c --arg id "$id" '.[$id]' <<< "$access")"
  users="$(printf '%s\n%s' "$users" "$hash" | jq -Rsc --arg n "$name" --arg mail "$name@$DOMAIN_HOME" --argjson groups "$service_groups" '
    split("\n") as [$users,$hash] | ($users | fromjson) + {($n): {displayname:$n, email:$mail, password:$hash, groups:$groups}}')"
done
jq -c '{users:.}' <<< "$users" | k0s_apply_file_secret authelia authelia-users users.json
