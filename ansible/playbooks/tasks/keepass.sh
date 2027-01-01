#!/usr/bin/env bash
set +x
set -eo pipefail

[[ -n "${KEEPASS_TTY:-}" && -c "$KEEPASS_TTY" ]]
exec <"$KEEPASS_TTY" 2>"$KEEPASS_TTY"
source "$(dirname "$0")/../../../common/secrets.sh"
secrets_init
value="$(secret_get "$1")"
secrets_clear
[[ -n "$value" ]]
# The pipe lookup strips trailing whitespace from its output.
printf '%s' "$value" | base64
