#!/bin/bash

set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../cluster-params.sh"
source "$DIR/../../secrets.sh"
k0s_secrets_init

ACCOUNTS="$(jq -c '.users | with_entries(select(.value.immichRole != null) | .value = .value.immichRole)' "$DIR/../../authelia/files/users.json")"
ADMIN_ID=user-01
ADMIN_USERNAME="$(k0s_secret_get "$ADMIN_ID-username")"
ADMIN_PASSWORD="$(k0s_secret_get "$ADMIN_ID-password")"
IMMICH_EMAIL="${ADMIN_USERNAME}@${DOMAIN_HOME}"
MEMBER_IDS="$(jq -r --arg owner "$ADMIN_ID" 'keys_unsorted[] | select(. != $owner)' <<< "$ACCOUNTS")"
IMMICH_API_URL="https://photos.${DOMAIN_HOME}/api"
LIBRARY_NAME="NAS Photos"
LIBRARY_IMPORT_PATHS='["/external"]'
LIBRARY_EXCLUSION_PATTERNS="$(kubectl get configmap immich-external-library-config --namespace immich -o jsonpath='{.data.exclusionPatterns}')"
ACCESS_TOKEN=""

if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$LIBRARY_EXCLUSION_PATTERNS" >/dev/null; then
  echo "ERROR: Immich external library exclusionPatterns must be a JSON array of strings." >&2
  exit 1
fi

# JSON-escape a value without passing it to jq as a process argument.
json_string() {
  printf '%s' "$1" | jq -Rs .
}

api_request() {
  local method="$1" path="$2" payload="${3:-}" quiet="${4:-false}" response auth_config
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
    if [[ "$quiet" != true ]]; then
      echo "ERROR: Immich API request ${method} ${path} failed with HTTP ${API_STATUS}." >&2
    fi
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
  SIGNUP_NAME="$(json_string "$ADMIN_USERNAME")"
  SIGNUP_PASSWORD="$(json_string "$ADMIN_PASSWORD")"
  SIGNUP_PAYLOAD="$(printf '{"email":%s,"name":%s,"password":%s}' \
    "$SIGNUP_EMAIL" "$SIGNUP_NAME" "$SIGNUP_PASSWORD")"
  api_request POST /auth/admin-sign-up "$SIGNUP_PAYLOAD"
  echo "Created the initial Immich administrator."
fi

LOGIN_EMAIL="$(json_string "$IMMICH_EMAIL")"
LOGIN_PASSWORD="$(json_string "$ADMIN_PASSWORD")"
LOGIN_PAYLOAD="$(printf '{"email":%s,"password":%s}' \
  "$LOGIN_EMAIL" "$LOGIN_PASSWORD")"
if ! api_request POST /auth/login "$LOGIN_PAYLOAD" true; then
  ADMIN_OLD_PASSWORD="$(k0s_secret_get "$ADMIN_ID-password-old")"
  if [[ "$ADMIN_OLD_PASSWORD" == "$ADMIN_PASSWORD" ]]; then
    echo "ERROR: Immich admin login failed with the current KeePass password." >&2
    exit 1
  fi

  OLD_LOGIN_PASSWORD="$(json_string "$ADMIN_OLD_PASSWORD")"
  OLD_LOGIN_PAYLOAD="$(printf '{"email":%s,"password":%s}' \
    "$LOGIN_EMAIL" "$OLD_LOGIN_PASSWORD")"
  if ! api_request POST /auth/login "$OLD_LOGIN_PAYLOAD" true; then
    echo "ERROR: Immich admin login failed with both current and previous KeePass passwords." >&2
    exit 1
  fi
  ACCESS_TOKEN="$(jq -er '.accessToken | select(type == "string" and length > 0)' <<< "$API_BODY")"

  CHANGE_PASSWORD="$(printf '{"password":%s,"newPassword":%s}' \
    "$OLD_LOGIN_PASSWORD" "$LOGIN_PASSWORD")"
  api_request POST /auth/change-password "$CHANGE_PASSWORD"

  if ! api_request POST /auth/login "$LOGIN_PAYLOAD"; then
    echo "ERROR: Immich admin password rotation could not be verified." >&2
    exit 1
  fi
  echo "Updated the Immich administrator password from the previous KeePass value."
fi
ACCESS_TOKEN="$(jq -er '.accessToken | select(type == "string" and length > 0)' <<< "$API_BODY")"
IMMICH_USER_ID="$(jq -er '.userId | select(type == "string" and length > 0)' <<< "$API_BODY")"

# The provisioning account owns the library. Reconcile the remaining accounts by role.
for id in $MEMBER_IDS; do
  ROLE="$(jq -er --arg id "$id" '.[$id]' <<< "$ACCOUNTS")"
  MEMBER_USERNAME="$(k0s_secret_get "$id-username")"
  MEMBER_PASSWORD="$(k0s_secret_get "$id-password")"
  MEMBER_EMAIL="${MEMBER_USERNAME}@${DOMAIN_HOME}"
  api_request GET /admin/users
  MATCH="$(printf '%s\n%s' "$(json_string "$MEMBER_EMAIL")" "$API_BODY" | jq -sc '
    (.[0] | ascii_downcase) as $email | [.[1][] | select((.email | ascii_downcase) == $email)]
    | if length > 1 then error("Ambiguous Immich account") else .[0] end')"
  MEMBER_ID="$(jq -r '.id // empty' <<< "$MATCH")"
  case "$ROLE" in
    admin)
      PROFILE="$(jq -cn --arg name "$MEMBER_USERNAME" '{name:$name,isAdmin:true}')"
      # Remove the zero-byte viewer restriction on promotion. Preserve other quotas.
      if jq -e '.quotaSizeInBytes == 0' <<< "$MATCH" >/dev/null; then
        PROFILE="$(jq '.quotaSizeInBytes = null' <<< "$PROFILE")"
      fi
      ;;
    viewer)
      PROFILE="$(jq -cn --arg name "$MEMBER_USERNAME" '{name:$name,isAdmin:false,quotaSizeInBytes:0}')"
      ;;
    *) echo "ERROR: Unsupported Immich role for $id." >&2; exit 1 ;;
  esac
  PAYLOAD="$(jq '.shouldChangePassword = false' <<< "$PROFILE")"
  MEMBER_LOGIN_PAYLOAD="$(printf '{"email":%s,"password":%s}' \
    "$(json_string "$MEMBER_EMAIL")" "$(json_string "$MEMBER_PASSWORD")")"
  if [[ -z "$MEMBER_ID" ]]; then
    PAYLOAD="$(printf '%s\n%s' "$PAYLOAD" "$(json_string "$MEMBER_PASSWORD")" | jq -sc '.[0] + {password: .[1]}')"
    PAYLOAD="$(printf '%s\n%s' "$PAYLOAD" "$(json_string "$MEMBER_EMAIL")" | jq -sc '.[0] + {email: .[1]}')"
    api_request POST /admin/users "$PAYLOAD"
    MEMBER_ID="$(jq -er '.id | select(type == "string" and length > 0)' <<< "$API_BODY")"
  else
    if ! api_request POST /auth/login "$MEMBER_LOGIN_PAYLOAD" true; then
      if [[ "$API_STATUS" != 401 ]]; then
        echo "ERROR: Could not verify the current Immich password for $id (HTTP $API_STATUS)." >&2
        exit 1
      fi
      PAYLOAD="$(printf '%s\n%s' "$PAYLOAD" "$(json_string "$MEMBER_PASSWORD")" | jq -sc '.[0] + {password: .[1]}')"
    fi
    api_request PUT "/admin/users/$MEMBER_ID" "$PAYLOAD"
  fi
  echo "Reconciled Immich $ROLE account for $id."
  if [[ "$ROLE" != viewer ]]; then continue; fi

  api_request GET '/partners?direction=shared-by'
  if ! jq -e --arg id "$MEMBER_ID" 'any(.[]; .id == $id)' <<< "$API_BODY" >/dev/null; then
    PARTNER_PAYLOAD="$(jq -cn --arg sharedWithId "$MEMBER_ID" '{sharedWithId: $sharedWithId}')"
    api_request POST /partners "$PARTNER_PAYLOAD"
    echo "Shared the administrator's Immich library with the viewer account."
  else
    echo "The administrator's Immich library is already shared with the viewer account."
  fi

  api_request GET '/partners?direction=shared-by'
  if ! jq -e --arg id "$MEMBER_ID" 'any(.[]; .id == $id and .inTimeline == true)' <<< "$API_BODY" >/dev/null; then
    ADMIN_ACCESS_TOKEN="$ACCESS_TOKEN"
    api_request POST /auth/login "$MEMBER_LOGIN_PAYLOAD"
    ACCESS_TOKEN="$(jq -er '.accessToken | select(type == "string" and length > 0)' <<< "$API_BODY")"
    api_request PUT "/partners/${IMMICH_USER_ID}" '{"inTimeline":true}'
    ACCESS_TOKEN="$ADMIN_ACCESS_TOKEN"
    echo "Enabled the shared library in the viewer's timeline."
  else
    echo "The shared library is already enabled in the viewer's timeline."
  fi
done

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
