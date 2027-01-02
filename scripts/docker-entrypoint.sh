#!/bin/bash
set -euo pipefail

export POSTGRES_DB="${POSTGRES_DB:-rainforce}"
export POSTGRES_USER="${POSTGRES_USER:-rainforce}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-change-me}"
export DATABASE_URL="${DATABASE_URL:-postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD}@127.0.0.1:5432/${POSTGRES_DB}?sslmode=disable}"
# Older installs saved PostgreSQL's former Compose service hostname.
if [[ "$DATABASE_URL" =~ ^(postgres(ql)?://[^/]*@)postgres(:5432/.*)$ ]]; then
  DATABASE_URL="${BASH_REMATCH[1]}127.0.0.1${BASH_REMATCH[3]}"
fi
export DATABASE_URL
export API_INTERNAL_URL="${API_INTERNAL_URL:-http://127.0.0.1:8080}"

postgres_pid=""
api_pid=""
frontend_pid=""

stop_services() {
  local pid
  for pid in "$frontend_pid" "$api_pid" "$postgres_pid"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done
  wait 2>/dev/null || true
}
trap 'stop_services' EXIT INT TERM

/usr/local/bin/docker-entrypoint.sh postgres &
postgres_pid=$!

for _ in $(seq 1 60); do
  if pg_isready -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; then
    break
  fi
  if ! kill -0 "$postgres_pid" 2>/dev/null; then
    echo "PostgreSQL stopped during startup" >&2
    exit 1
  fi
  sleep 1
done

if ! pg_isready -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; then
  echo "PostgreSQL did not become ready" >&2
  exit 1
fi

cd /opt/rainforce/frontend
/usr/local/bin/rainforce-api &
api_pid=$!

node ./dist/server/entry.mjs &
frontend_pid=$!

set +e
wait -n "$postgres_pid" "$api_pid" "$frontend_pid"
status=$?
set -e

echo "A Rainforce process stopped unexpectedly" >&2
exit "$status"
