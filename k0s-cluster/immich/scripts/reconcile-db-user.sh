#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../../users.sh"
k0s_secrets_init
SERVICE_USER="$(k0s_service_user immich-db)"

NAMESPACE=immich
POD=immich-postgres-0
DB_USERNAME="$(k0s_secret_get "${SERVICE_USER}-username")"
DB_PASSWORD="$(k0s_secret_get "${SERVICE_USER}-password")"

if [[ ! "$DB_USERNAME" =~ ^[a-z_][a-z0-9_]*$ ]]; then
  echo "ERROR: ${SERVICE_USER}-username must be a lowercase PostgreSQL role name (letters, digits, underscores)." >&2
  exit 1
fi
if [[ "$DB_USERNAME" == postgres ]]; then
  echo "ERROR: ${SERVICE_USER}-username cannot be 'postgres'; that role is reserved for database administration." >&2
  exit 1
fi
case "$DB_PASSWORD" in
  *$'\n'*|*$'\r'*)
    echo "ERROR: ${SERVICE_USER}-password must be a single-line value for Immich PostgreSQL." >&2
    exit 1
    ;;
esac

kubectl rollout status statefulset/immich-postgres --namespace "$NAMESPACE" --timeout=300s

psql_as_postgres() {
  kubectl exec -n "$NAMESPACE" "$POD" -- \
    psql -X -v ON_ERROR_STOP=1 -U postgres -d immich "$@"
}

if ! psql_as_postgres -At -c 'SELECT 1' >/dev/null 2>&1; then
  echo "ERROR: Cannot connect to Immich PostgreSQL as its admin role." >&2
  exit 1
fi

if ! psql_as_postgres -At -c "SELECT 1 FROM pg_roles WHERE rolname = '$DB_USERNAME'" | grep -Fxq 1; then
  psql_as_postgres -c "CREATE ROLE \"$DB_USERNAME\" WITH LOGIN SUPERUSER" >/dev/null
fi

psql_as_postgres -c "ALTER ROLE \"$DB_USERNAME\" WITH LOGIN SUPERUSER" >/dev/null
psql_as_postgres -c "ALTER DATABASE immich OWNER TO \"$DB_USERNAME\"" >/dev/null

# psql's \password command reads both entries from stdin, keeping the password
# out of command arguments and SQL text.
for role in postgres "$DB_USERNAME"; do
  printf '%s\n%s\n' "$DB_PASSWORD" "$DB_PASSWORD" \
    | kubectl exec -i -n "$NAMESPACE" "$POD" -- \
        psql -X -v ON_ERROR_STOP=1 -U postgres -d immich -c "\\password $role" >/dev/null
done

echo "Reconciled Immich PostgreSQL credentials for role $DB_USERNAME."
