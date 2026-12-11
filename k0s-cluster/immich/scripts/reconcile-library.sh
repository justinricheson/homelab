#!/bin/bash

set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../cluster-params.sh"
source "$DIR/../../scripts/secrets.sh"
k0s_secrets_init

COMMON_USERNAME="$(k0s_secret_get common-username)"
COMMON_PASSWORD="$(k0s_secret_get common-password)"
IMMICH_EMAIL="${COMMON_USERNAME}@${DOMAIN_HOME}"
IMMICH_API_URL="https://photos.${DOMAIN_HOME}/api"
LIBRARY_NAME="NAS Photos"
LIBRARY_IMPORT_PATHS='["/external"]'
LIBRARY_EXCLUSION_PATTERNS="$(kubectl get configmap immich-external-library-config --namespace immich -o jsonpath='{.data.exclusionPatterns}')"
ACCESS_TOKEN=""

if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$LIBRARY_EXCLUSION_PATTERNS" >/dev/null; then
  echo "ERROR: Immich external library exclusionPatterns must be a JSON array of strings." >&2
  exit 1
fi

case "$COMMON_USERNAME$COMMON_PASSWORD" in
  *$'\n'*|*$'\r'*)
    echo "ERROR: Common Immich credentials must be single-line values." >&2
    exit 1
    ;;
esac
if [[ ! "$COMMON_USERNAME" =~ ^[a-zA-Z0-9._+-]+$ ]]; then
  echo "ERROR: common-username must be suitable for an email address." >&2
  exit 1
fi

# JSON-escape a value without passing it to jq as a process argument.
json_string() {
  printf '%s' "$1" | jq -Rs .
}

api_request() {
  local method="$1" path="$2" payload="${3:-}" response auth_config
  local -a curl_args

  curl_args=(--silent --show-error --connect-timeout 5 --max-time 60 \
    --request "$method" --write-out $'\n%{http_code}')
  if [[ -n "$ACCESS_TOKEN" ]]; then
    auth_config="header = \"Authorization: Bearer ${ACCESS_TOKEN}\""
  fi

  if [[ "$method" == GET || -z "$payload" ]]; then
    if [[ -n "$ACCESS_TOKEN" ]]; then
      if ! response="$(printf '%s\n' "$auth_config" | curl --config - "${curl_args[@]}" "${IMMICH_API_URL}${path}")"; then
        echo "ERROR: Could not contact the Immich API at ${path}." >&2
        return 1
      fi
    elif ! response="$(curl "${curl_args[@]}" "${IMMICH_API_URL}${path}")"; then
      echo "ERROR: Could not contact the Immich API at ${path}." >&2
      return 1
    fi
  else
    if [[ -n "$ACCESS_TOKEN" ]]; then
      if ! response="$(printf '%s\n' "$auth_config" | curl --config - "${curl_args[@]}" \
        --header 'Content-Type: application/json' --data-binary @/dev/fd/3 \
        3<<<"$payload" "${IMMICH_API_URL}${path}")"; then
        echo "ERROR: Could not contact the Immich API at ${path}." >&2
        return 1
      fi
    elif ! response="$(printf '%s' "$payload" | curl "${curl_args[@]}" \
      --header 'Content-Type: application/json' --data-binary @- \
      "${IMMICH_API_URL}${path}")"; then
      echo "ERROR: Could not contact the Immich API at ${path}." >&2
      return 1
    fi
  fi

  API_STATUS="${response##*$'\n'}"
  API_BODY="${response%$'\n'*}"
  if [[ ! "$API_STATUS" =~ ^2[0-9][0-9]$ ]]; then
    if [[ "$method" == GET && "$path" == /server/config && "$API_STATUS" == 503 ]]; then
      return 1
    fi
    echo "ERROR: Immich API request ${method} ${path} failed with HTTP ${API_STATUS}." >&2
    return 1
  fi
}

wait_for_server_config() {
  local attempt
  for attempt in {1..30}; do
    if api_request GET /server/config; then
      return 0
    fi
    if [[ "${API_STATUS:-}" != 503 ]]; then
      return 1
    fi
    if [[ "$attempt" -lt 30 ]]; then
      echo "Immich API is starting (HTTP 503); retrying in 2 seconds..."
      sleep 2
    fi
  done
  echo "ERROR: Immich API did not become ready after 60 seconds." >&2
  return 1
}

wait_for_server_config
if [[ "$(jq -r '.isInitialized // false' <<< "$API_BODY")" != true ]]; then
  SIGNUP_EMAIL="$(json_string "$IMMICH_EMAIL")"
  SIGNUP_NAME="$(json_string "$COMMON_USERNAME")"
  SIGNUP_PASSWORD="$(json_string "$COMMON_PASSWORD")"
  SIGNUP_PAYLOAD="$(printf '{"email":%s,"name":%s,"password":%s}' \
    "$SIGNUP_EMAIL" "$SIGNUP_NAME" "$SIGNUP_PASSWORD")"
  api_request POST /auth/admin-sign-up "$SIGNUP_PAYLOAD"
  echo "Created the initial Immich administrator."
fi

LOGIN_EMAIL="$(json_string "$IMMICH_EMAIL")"
LOGIN_PASSWORD="$(json_string "$COMMON_PASSWORD")"
LOGIN_PAYLOAD="$(printf '{"email":%s,"password":%s}' \
  "$LOGIN_EMAIL" "$LOGIN_PASSWORD")"
if ! api_request POST /auth/login "$LOGIN_PAYLOAD"; then
  echo "ERROR: Immich is initialized, but login failed. Its admin must use ${IMMICH_EMAIL} and the KeePass common-password." >&2
  exit 1
fi
ACCESS_TOKEN="$(jq -er '.accessToken | select(type == "string" and length > 0)' <<< "$API_BODY")"
IMMICH_USER_ID="$(jq -er '.userId | select(type == "string" and length > 0)' <<< "$API_BODY")"

api_request GET /libraries
LIBRARIES="$(jq -c --arg owner "$IMMICH_USER_ID" --arg name "$LIBRARY_NAME" \
  '[.[] | select(.ownerId == $owner and (.name == $name or ((.importPaths // []) | index("/external") != null)))]' \
  <<< "$API_BODY")"
LIBRARY_COUNT="$(jq -r 'length' <<< "$LIBRARIES")"
if [[ "$LIBRARY_COUNT" -gt 1 ]]; then
  echo "ERROR: More than one Immich library matches the NAS photos configuration; resolve the duplicate libraries first." >&2
  exit 1
fi

SCAN_NEEDED=0
if [[ "$LIBRARY_COUNT" -eq 0 ]]; then
  LIBRARY_PAYLOAD="$(jq -cn \
    --arg name "$LIBRARY_NAME" \
    --arg ownerId "$IMMICH_USER_ID" \
    --argjson importPaths "$LIBRARY_IMPORT_PATHS" \
    --argjson exclusionPatterns "$LIBRARY_EXCLUSION_PATTERNS" \
    '{name: $name, ownerId: $ownerId, importPaths: $importPaths, exclusionPatterns: $exclusionPatterns}')"
  api_request POST /libraries "$LIBRARY_PAYLOAD"
  LIBRARY_ID="$(jq -er '.id | select(type == "string" and length > 0)' <<< "$API_BODY")"
  SCAN_NEEDED=1
else
  CURRENT_LIBRARY="$(jq -c '.[0]' <<< "$LIBRARIES")"
  LIBRARY_ID="$(jq -er '.id | select(type == "string" and length > 0)' <<< "$CURRENT_LIBRARY")"
  if ! jq -e \
    --arg name "$LIBRARY_NAME" \
    --argjson importPaths "$LIBRARY_IMPORT_PATHS" \
    --argjson exclusionPatterns "$LIBRARY_EXCLUSION_PATTERNS" \
    '(.name == $name) and ((.importPaths | sort) == ($importPaths | sort)) and ((.exclusionPatterns | sort) == ($exclusionPatterns | sort))' \
    <<< "$CURRENT_LIBRARY" >/dev/null; then
    LIBRARY_PAYLOAD="$(jq -cn \
      --arg name "$LIBRARY_NAME" \
      --argjson importPaths "$LIBRARY_IMPORT_PATHS" \
      --argjson exclusionPatterns "$LIBRARY_EXCLUSION_PATTERNS" \
      '{name: $name, importPaths: $importPaths, exclusionPatterns: $exclusionPatterns}')"
    api_request PUT "/libraries/${LIBRARY_ID}" "$LIBRARY_PAYLOAD"
    SCAN_NEEDED=1
  fi
fi

if [[ "$SCAN_NEEDED" -eq 1 ]]; then
  api_request POST "/libraries/${LIBRARY_ID}/scan"
  echo "Configured the NAS photos library and queued a scan."
else
  echo "NAS photos library is already configured; no scan needed."
fi
