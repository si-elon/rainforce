#!/usr/bin/env bash
set -Eeuo pipefail

readonly old_postgres_dir="${1:?usage: migrate-postgres.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR DATA_DIR}"
readonly new_postgres_dir="${2:?usage: migrate-postgres.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR DATA_DIR}"
readonly data_dir="${3:?usage: migrate-postgres.sh OLD_POSTGRES_DIR NEW_POSTGRES_DIR DATA_DIR}"
readonly data_parent="$(dirname "$data_dir")"

fail() {
  printf 'Rainforce database upgrade: %s\n' "$*" >&2
  exit 1
}

[[ -s "$data_dir/PG_VERSION" ]] || exit 0
readonly old_major="$(<"$data_dir/PG_VERSION")"
[[ -x "$old_postgres_dir/bin/pg_ctl" ]] ||
  fail "PostgreSQL $old_major migration tools are missing"
[[ -x "$new_postgres_dir/bin/postgres" ]] ||
  fail "new PostgreSQL server binary is missing"

readonly new_version="$("$new_postgres_dir/bin/postgres" --version | awk '{print $3}')"
readonly new_major="${new_version%%.*}"
[[ "$old_major" != "$new_major" ]] || exit 0
[[ "$old_major" == "17" && "$new_major" == "19" ]] ||
  fail "cannot migrate PostgreSQL $old_major to $new_version; supported upgrade is 17 to 19"

readonly backup_dir="${data_dir}.backup-$old_major"
[[ ! -e "$backup_dir" ]] ||
  fail "preserving the existing backup at $backup_dir; refusing to overwrite it"

mkdir -p -- "$data_parent"
readonly work_dir="$(mktemp -d "$data_parent/.postgres-upgrade.XXXXXXXX")"
readonly socket_root="$(mktemp -d /tmp/rainforce-pg-upgrade.XXXXXXXX)"
chmod 700 -- "$work_dir" "$socket_root"
readonly staging_dir="$work_dir/postgresql"
readonly old_socket="$socket_root/old"
readonly new_socket="$socket_root/new"
readonly dump_file="$work_dir/cluster.sql"
readonly migration_admin="rainforce_upgrade_${UID}_${RANDOM}"

mkdir -m 700 -- "$old_socket" "$new_socket"
migration_complete=false

run_pg() {
  local postgres_dir=$1
  shift
  PATH="$postgres_dir/bin:$PATH" \
    LD_LIBRARY_PATH="$postgres_dir/lib:$postgres_dir/lib/postgresql${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$@"
}

stop_if_running() {
  local postgres_dir=$1
  local cluster_dir=$2
  if run_pg "$postgres_dir" "$postgres_dir/bin/pg_ctl" \
    --pgdata="$cluster_dir" status >/dev/null 2>&1; then
    run_pg "$postgres_dir" "$postgres_dir/bin/pg_ctl" \
      --pgdata="$cluster_dir" --mode=fast --wait stop
  fi
}

cleanup() {
  local status=$?
  local sockets_safe=true
  trap - EXIT
  if ! stop_if_running "$new_postgres_dir" "$staging_dir"; then
    printf 'Could not stop the staged PostgreSQL 19.0 server; inspect %s\n' "$staging_dir" >&2
    sockets_safe=false
    status=1
  fi
  if ! stop_if_running "$old_postgres_dir" "$data_dir"; then
    printf 'Could not stop the PostgreSQL 17 server; inspect %s\n' "$data_dir" >&2
    sockets_safe=false
    status=1
  fi
  if [[ "$migration_complete" == true ]]; then
    if ! rm -rf -- "$work_dir"; then
      printf 'Could not remove temporary migration files at %s\n' "$work_dir" >&2
      status=1
    fi
  else
    printf 'Migration data and logs were preserved at %s\n' "$work_dir" >&2
  fi
  if [[ "$sockets_safe" == true ]] && ! rm -rf -- "$socket_root"; then
    printf 'Could not remove temporary socket directory %s\n' "$socket_root" >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT

if run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" status >/dev/null 2>&1; then
  run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
    --pgdata="$data_dir" --mode=fast --wait stop
fi

run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" \
  --log="$work_dir/postgresql-17.log" \
  --options="-c listen_addresses='' -c unix_socket_directories='$old_socket' -c unix_socket_permissions=0700" \
  --wait start
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_dumpall" \
  --host="$old_socket" \
  --username=rainforce_admin \
  --file="$dump_file"
run_pg "$old_postgres_dir" "$old_postgres_dir/bin/pg_ctl" \
  --pgdata="$data_dir" --mode=fast --wait stop

run_pg "$new_postgres_dir" "$new_postgres_dir/bin/initdb" \
  --pgdata="$staging_dir" \
  --username="$migration_admin" \
  --auth-local=trust \
  --auth-host=reject \
  --encoding=UTF8 \
  --locale=C >"$work_dir/initdb.log"
printf "listen_addresses = ''\nunix_socket_directories = '%s'\nunix_socket_permissions = 0700\n" \
  "$new_socket" >"$staging_dir/postgresql.auto.conf"
run_pg "$new_postgres_dir" "$new_postgres_dir/bin/pg_ctl" \
  --pgdata="$staging_dir" \
  --log="$work_dir/postgresql-19.log" \
  --wait start
run_pg "$new_postgres_dir" "$new_postgres_dir/bin/psql" \
  --host="$new_socket" \
  --username="$migration_admin" \
  --dbname=postgres \
  --set=ON_ERROR_STOP=1 \
  --file="$dump_file" >"$work_dir/restore.log"

version_num="$(run_pg "$new_postgres_dir" "$new_postgres_dir/bin/psql" \
  --host="$new_socket" \
  --username="$migration_admin" \
  --dbname=postgres \
  --tuples-only \
  --no-align \
  --command="SELECT current_setting('server_version_num')::integer")"
[[ "$version_num" -ge 190000 ]] ||
  fail "staged database reports server version number $version_num, not PostgreSQL 19"

run_pg "$new_postgres_dir" "$new_postgres_dir/bin/pg_ctl" \
  --pgdata="$staging_dir" --mode=fast --wait stop

mv -- "$data_dir" "$backup_dir"
if ! mv -- "$staging_dir" "$data_dir"; then
  if ! mv -- "$backup_dir" "$data_dir"; then
    fail "could not install the new data directory or restore the original; preserve $backup_dir and $staging_dir"
  fi
  fail "could not switch to PostgreSQL 19; the original data directory was restored"
fi

migration_complete=true
printf 'PostgreSQL %s data migrated to %s; original data is preserved at %s\n' \
  "$new_version" "$data_dir" "$backup_dir"
