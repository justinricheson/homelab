#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/secrets.sh"

# Return {user ID: {service: role}} in YAML order, optionally scoped to one service.
# Credentials are looked up separately and never included in this JSON.
k0s_user_access() {
  local access ids id username password seen=""
  access="$(ruby -ryaml -rjson -e '
    config = YAML.safe_load(File.read(ARGV.fetch(0)))
    groups = config.fetch("groups")
    roles = config.fetch("roles", {})
    access = {}
    config.fetch("users").each do |id, user|
      abort "Invalid user ID in users.yaml" unless /\A[a-zA-Z0-9_-]+\z/.match?(id)
      grants = user.fetch("groups").flat_map { |group| groups.fetch(group).fetch("services") }
      grants.each do |grant|
        service, role = grant.split(":", 2)
        next unless ARGV[1].empty? || service == ARGV[1]
        allowed = roles.fetch(service, [nil])
        rank = allowed.index(role) or abort "Unknown role for #{service} in users.yaml"
        account = access[id] ||= {}
        account[service] = role unless account.key?(service) && allowed.index(account[service]) <= rank
      end
    end
    puts JSON.generate(access)
  ' "$(dirname "${BASH_SOURCE[0]}")/users.yaml" "${1:-}")" || return 1

  # Require literal login names, unique even when compared case-insensitively.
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

# Select the first account granted a service or service:role for single-login tasks.
k0s_service_user() {
  local service="${1%%:*}" role=""
  if [[ "$1" == *:* ]]; then role="${1#*:}"; fi
  k0s_user_access "$service" | jq -er --arg service "$service" --arg role "$role" '
    first(to_entries[] | select($role == "" or .value[$service] == $role) | .key)
    // error("No matching account for " + $service + " in users.yaml")'
}
