#!/usr/bin/env bash
set -Eeuo pipefail

readonly old_postgres_dir="${1:?usage: test-postgres-migration.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR TEST_DATA_HOME}"
readonly new_postgres_dir="${2:?usage: test-postgres-migration.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR TEST_DATA_HOME}"
readonly test_data_home="${3:?usage: test-postgres-migration.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR TEST_DATA_HOME}"
readonly data_dir="$test_data_home/rainforce-data/postgresql"
readonly socket_root="$(mktemp -d /tmp/rainforce-pg-migration-test.XXXXXXXX)"
readonly socket_dir="$socket_root/old"
readonly script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly migration_script="${4:-$script_dir/migrate-postgres.sh}"
old_postgres_started=false
new_postgres_started=false

fail() {
  printf 'PostgreSQL migration test failed: %s\n' "$*" >&2
  exit 1
}

run_pg() {
  local postgres_dir=$1
  shift
  PATH="$postgres_dir/bin:$PATH" \
    LD_LIBRARY_PATH="$postgres_dir/lib:$postgres_dir/lib/postgresql${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$@"
}

cleanup() {
  local status=$?
  trap - EXIT
  if [[ "$new_postgres_started" == true ]]; then
    if ! run_pg "$new_postgres_dir" "$new_postgres_dir/bin/pg_ctl" \
      --pgdata="$data_dir" --mode=fast --wait stop; then
      printf 'Could not stop the PostgreSQL 19 test server at %s\n' "$data_dir" >&2
      status=1
    fi
  fi
  if [[ "$old_postgres_started" == true ]]; then
    if ! run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
      --pgdata="$data_dir" --mode=fast --wait stop; then
      printf 'Could not stop the PostgreSQL 17 test server at %s\n' "$data_dir" >&2
      status=1
    fi
  fi
  if ! rm -rf -- "$socket_root"; then
    printf 'Could not remove test socket directory %s\n' "$socket_root" >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT

mkdir -p -- "$(dirname "$data_dir")" "$socket_dir"
chmod 700 -- "$test_data_home" "$test_data_home/rainforce-data" "$socket_root" "$socket_dir"
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/initdb" \
  --pgdata="$data_dir" \
  --username=rainforce_admin \
  --auth-local=trust \
  --auth-host=reject \
  --encoding=UTF8 \
  --locale=C >"$test_data_home/postgresql-17-initdb.log"
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" \
  --log="$test_data_home/postgresql-17.log" \
  --options="-c listen_addresses='' -c unix_socket_directories='$socket_dir' -c unix_socket_permissions=0700" \
  --wait start
old_postgres_started=true
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/createuser" \
  --host="$socket_dir" \
  --username=rainforce_admin \
  --no-superuser \
  --no-createdb \
  --no-createrole \
  rainforce
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/createdb" \
  --host="$socket_dir" \
  --username=rainforce_admin \
  --owner=rainforce \
  rainforce
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/psql" \
  --host="$socket_dir" \
  --username=rainforce \
  --dbname=rainforce \
  --set=ON_ERROR_STOP=1 \
  --command="CREATE TABLE migration_probe (id INTEGER PRIMARY KEY, value TEXT NOT NULL); INSERT INTO migration_probe VALUES (1, 'preserved-study-data');" >/dev/null
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" --mode=fast --wait stop
old_postgres_started=false

bash "$migration_script" \
  "$old_postgres_dir" "$new_postgres_dir" "$data_dir"
[[ "$(<"$data_dir/PG_VERSION")" == "19" ]] ||
  fail "upgraded cluster does not report PostgreSQL 19"
[[ -s "${data_dir}.backup-17/PG_VERSION" ]] ||
  fail "original PostgreSQL 17 cluster was not retained"

run_pg "$new_postgres_dir" "$new_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" \
  --options="-c listen_addresses='' -c unix_socket_directories='$socket_dir' -c unix_socket_permissions=0700" \
  --wait start
new_postgres_started=true
readonly server_version_num="$(run_pg "$new_postgres_dir" "$new_postgres_dir/bin/psql" \
  --host="$socket_dir" \
  --username=rainforce_admin \
  --dbname=postgres \
  --tuples-only \
  --no-align \
  --command="SELECT current_setting('server_version_num')::integer")"
[[ "$server_version_num" -ge 190000 ]] ||
  fail "server reports version number $server_version_num"
readonly restored_value="$(run_pg "$new_postgres_dir" "$new_postgres_dir/bin/psql" \
  --host="$socket_dir" \
  --username=rainforce \
  --dbname=rainforce \
  --tuples-only \
  --no-align \
  --command="SELECT value FROM migration_probe WHERE id = 1")"
[[ "$restored_value" == "preserved-study-data" ]] ||
  fail "database contents did not survive the major-version upgrade"
run_pg "$new_postgres_dir" "$new_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" --mode=fast --wait stop
new_postgres_started=false

printf 'PostgreSQL 17 to 19 migration test passed; original data and sample row were preserved.\n'
