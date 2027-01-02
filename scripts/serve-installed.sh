#!/usr/bin/env bash
set -Eeuo pipefail

readonly app_dir="${1:?usage: serve-installed.sh APP_DIR}"
readonly source_dir="$app_dir/source"
readonly data_home="$(dirname "$app_dir")"
readonly postgres_dir="$source_dir/postgresql"
readonly postgres_data_dir="$data_home/rainforce-data/postgresql"
readonly postgres_socket_dir="/tmp/rainforce-pg-$UID"
readonly example_database_url="postgres://rainforce:change-me@127.0.0.1:5432/rainforce?sslmode=disable"

export GO_BACKEND_HOST="${GO_BACKEND_HOST:-${GO_API_HOST:-127.0.0.1}}"
export GO_BACKEND_PORT="${GO_BACKEND_PORT:-${GO_API_PORT:-8080}}"
export GO_BACKEND_URL="${GO_BACKEND_URL:-${API_INTERNAL_URL:-http://127.0.0.1:$GO_BACKEND_PORT}}"
export FRONTEND_HOST="${FRONTEND_HOST:-127.0.0.1}"
export FRONTEND_PORT="${FRONTEND_PORT:-4173}"
export PUBLIC_APP_URL="${PUBLIC_APP_URL:-http://127.0.0.1:$FRONTEND_PORT}"
export RAINFORCE_CONTENT_SEED="$app_dir/content-seed.json"
export HOST="$FRONTEND_HOST"
export PORT="$FRONTEND_PORT"

use_bundled_postgres=false
api_pid=""
frontend_pid=""
stop_services() {
  local pid
  for pid in "$frontend_pid" "$api_pid"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done
  wait 2>/dev/null || true
  if [[ "$use_bundled_postgres" == true ]] &&
    "$postgres_dir/bin/pg_ctl" --pgdata="$postgres_data_dir" status >/dev/null 2>&1; then
    "$postgres_dir/bin/pg_ctl" --pgdata="$postgres_data_dir" --mode=fast --wait stop
  fi
  if [[ "$use_bundled_postgres" == true ]]; then
    rmdir -- "$postgres_socket_dir" 2>/dev/null || true
  fi
}
trap stop_services EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -z "${DATABASE_URL:-}" || "$DATABASE_URL" == "$example_database_url" ]]; then
  use_bundled_postgres=true
  export PATH="$postgres_dir/bin:$PATH"
  export LD_LIBRARY_PATH="$postgres_dir/lib:$postgres_dir/lib/postgresql${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  mkdir -p -- "$postgres_data_dir" "$postgres_socket_dir"
  chmod 700 -- "$postgres_data_dir" "$postgres_socket_dir"
  if [[ -s "$postgres_data_dir/PG_VERSION" ]]; then
    data_major="$(<"$postgres_data_dir/PG_VERSION")"
    [[ "$data_major" == "19" ]] || {
      printf 'Rainforce database: PostgreSQL %s data must be upgraded before starting PostgreSQL 19.0\n' "$data_major" >&2
      exit 1
    }
  else
    "$postgres_dir/bin/initdb" \
      --pgdata="$postgres_data_dir" \
      --username=rainforce_admin \
      --auth-local=trust \
      --auth-host=reject \
      --encoding=UTF8 \
      --locale=C
  fi
  printf "listen_addresses = ''\nunix_socket_directories = '%s'\nunix_socket_permissions = 0700\n" \
    "$postgres_socket_dir" >"$postgres_data_dir/postgresql.auto.conf"
  if ! "$postgres_dir/bin/pg_ctl" --pgdata="$postgres_data_dir" status >/dev/null 2>&1; then
    "$postgres_dir/bin/pg_ctl" \
      --pgdata="$postgres_data_dir" \
      --log="$postgres_data_dir/postgresql.log" \
      --wait start
  fi
  if [[ "$("$postgres_dir/bin/psql" --host="$postgres_socket_dir" --username=rainforce_admin --dbname=postgres --tuples-only --no-align --command="SELECT 1 FROM pg_roles WHERE rolname = 'rainforce'")" != "1" ]]; then
    "$postgres_dir/bin/createuser" \
      --host="$postgres_socket_dir" \
      --username=rainforce_admin \
      --no-superuser \
      --no-createdb \
      --no-createrole \
      rainforce
  fi
  if [[ "$("$postgres_dir/bin/psql" --host="$postgres_socket_dir" --username=rainforce_admin --dbname=postgres --tuples-only --no-align --command="SELECT 1 FROM pg_database WHERE datname = 'rainforce'")" != "1" ]]; then
    "$postgres_dir/bin/createdb" \
      --host="$postgres_socket_dir" \
      --username=rainforce_admin \
      --owner=rainforce \
      rainforce
  fi
  export DATABASE_URL="postgresql://rainforce@/rainforce?host=$postgres_socket_dir&sslmode=disable"
fi

"$app_dir/rainforce-backend" &
api_pid=$!
(cd "$source_dir/frontend" && exec "$source_dir/node" ./dist/server/entry.mjs) &
frontend_pid=$!

wait -n "$api_pid" "$frontend_pid"
