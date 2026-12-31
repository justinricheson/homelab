#!/usr/bin/env bash

# Keep KeePassXC notes in memory. Never enable shell tracing in callers.
source "$(dirname "${BASH_SOURCE[0]}")/../keepass.env"

# Never inherit the notes or an export flag from the calling environment.
unset KEEPASS_NOTES

secrets_init() {
  if [[ -n "${KEEPASS_NOTES:-}" ]]; then
    return 0
  fi
  if ! command -v keepassxc-cli >/dev/null 2>&1; then
    echo "ERROR: KeePassXC CLI (keepassxc-cli) is required." >&2
    return 1
  fi
  if [[ ! -f "$K0S_KEEPASS_DB" ]]; then
    echo "ERROR: KeePassXC database not found. Set K0S_KEEPASS_DB to its path." >&2
    return 1
  fi
  if [[ ! -t 0 ]]; then
    echo "ERROR: Run this script from an interactive terminal to unlock KeePassXC." >&2
    return 1
  fi

  echo "Unlock KeePassXC to read the Homelab credentials." >&2
  if ! KEEPASS_NOTES="$(keepassxc-cli show --show-protected --attributes Notes \
    "$K0S_KEEPASS_DB" "$K0S_KEEPASS_ENTRY")"; then
    echo "ERROR: Could not read KeePassXC entry $K0S_KEEPASS_ENTRY." >&2
    return 1
  fi
  if [[ -z "$KEEPASS_NOTES" ]]; then
    echo "ERROR: KeePassXC entry notes are empty." >&2
    return 1
  fi
}

secrets_clear() {
  unset KEEPASS_NOTES
}

secret_get() {
  local wanted="$1" line entry key value result="" matches=0
  if [[ -z "${KEEPASS_NOTES:-}" ]]; then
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
  done <<< "$KEEPASS_NOTES"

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
