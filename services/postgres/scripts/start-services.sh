#!/bin/sh

# Start cron as root
crond -f &

# Create or update the read-only `datadog` user that the Datadog Agent's Postgres check
# uses, once the server accepts connections. Runs on every start so existing databases
# get the user too. https://docs.datadoghq.com/integrations/postgres/
#
# The session turns off statement logging first so the password never reaches the
# server log, and the `datadog` role's own monitoring queries are not logged.
ensure_datadog_user() {
  attempt=0
  while [ "$attempt" -lt 300 ]; do
    attempt=$((attempt + 1))
    if su-exec postgres pg_isready -q &&
      su-exec postgres psql -X -q -v ON_ERROR_STOP=1 \
        --username "${POSTGRES_USER:-postgres}" --dbname postgres \
        -v datadog_password="$DATADOG_PG_PASSWORD" >/dev/null 2>&1 <<'SQL'
SET log_statement = 'none';
SET log_min_duration_statement = -1;
SET log_min_error_statement = 'panic';
SELECT 'CREATE ROLE datadog' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'datadog')\gexec
ALTER ROLE datadog WITH LOGIN PASSWORD :'datadog_password';
ALTER ROLE datadog SET log_min_duration_statement = -1;
GRANT pg_monitor TO datadog;
GRANT SELECT ON pg_stat_database TO datadog;
SQL
    then
      echo "Datadog monitoring user is ready"
      return 0
    fi
    sleep 2
  done
  echo "Could not create the Datadog monitoring user; the Datadog Postgres check will fail to connect" >&2
}

# After the exec below, the postmaster becomes this job's parent and treats an unusual
# child exit status as a crash, so the job always exits 0.
if [ -n "${DATADOG_PG_PASSWORD:-}" ]; then
  (ensure_datadog_user; exit 0) &
fi

# Ensure data directory has correct permissions
chown -R postgres:postgres /var/lib/postgresql/data
chmod -R 0700 /var/lib/postgresql/data

# Switch to the postgres user and start PostgreSQL using the original entrypoint
exec su-exec postgres docker-entrypoint.sh "$@"
