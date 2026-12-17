#!/usr/bin/env bash
# Run the same SQL through kubectl exec or docker compose exec against the running database.
set -euo pipefail
: "${1:?Pass the exec command for the target Postgres container}"
: "${DATADOG_PG_PASSWORD:?Supply the monitoring password from your secret manager}"
if [[ "$DATADOG_PG_PASSWORD" == *$'\n'* || "$DATADOG_PG_PASSWORD" == *$'\r'* ]]; then
  echo "Use a single-line Postgres monitoring password." >&2
  exit 2
fi

# Send the credential over stdin. Quoting a psql variable handles passwords containing SQL punctuation.
{
  printf '%s\n' "$DATADOG_PG_PASSWORD"
  cat <<'SQL'
\getenv monitor_password DATADOG_PG_PASSWORD
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('storedog:datadog-role'));
DO $role$
DECLARE
  existing pg_roles%ROWTYPE;
BEGIN
  SELECT * INTO existing FROM pg_roles WHERE rolname = 'datadog';
  IF NOT FOUND THEN
    CREATE ROLE datadog;
    COMMENT ON ROLE datadog IS 'Managed by Storedog Datadog setup';
  ELSIF shobj_description(existing.oid, 'pg_authid') IS DISTINCT FROM 'Managed by Storedog Datadog setup'
     OR existing.rolsuper OR existing.rolcreaterole OR existing.rolcreatedb
     OR existing.rolreplication OR existing.rolbypassrls
     OR EXISTS (SELECT FROM pg_auth_members WHERE member = existing.oid AND roleid <> 'pg_monitor'::regrole)
  THEN
    RAISE EXCEPTION 'Existing role datadog is unmanaged or privileged; refusing to change its password';
  END IF;
END
$role$;
ALTER ROLE datadog WITH LOGIN PASSWORD :'monitor_password';
GRANT pg_monitor TO datadog;
GRANT SELECT ON pg_stat_database TO datadog;
COMMIT;
SQL
} | "$@" sh -ec '
  IFS= read -r DATADOG_PG_PASSWORD
  export DATADOG_PG_PASSWORD
  export PGOPTIONS="-c log_statement=none -c log_min_duration_statement=-1 -c log_min_error_statement=panic -c log_parameter_max_length_on_error=0"
  psql -Xq --set=ON_ERROR_STOP=1 -U "${POSTGRES_USER:-postgres}" -d postgres
  unset PGOPTIONS
  PGPASSWORD="$DATADOG_PG_PASSWORD" psql -Xq --set=ON_ERROR_STOP=1 -h 127.0.0.1 -U datadog -d postgres -c "SELECT datname FROM pg_stat_database LIMIT 1"
'
