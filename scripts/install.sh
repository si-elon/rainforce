#!/usr/bin/env bash
set -Eeuo pipefail

readonly release_download="https://github.com/si-elon/rainforce/releases/latest/download"
readonly data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
readonly config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
readonly app_dir="$data_home/rainforce"
readonly source_dir="$app_dir/source"
readonly postgres_data_dir="$data_home/rainforce-data/postgresql"
readonly example_database_url="postgres://rainforce:change-me@127.0.0.1:5432/rainforce?sslmode=disable"
readonly unit_dir="$config_home/systemd/user"
readonly env_file="$app_dir/.env"
readonly unit_file="$unit_dir/rainforce.service"

fail() {
  printf 'Rainforce installer: %s\n' "$*" >&2
  exit 1
}

for command_name in \
  chmod cp curl gzip mkdir mktemp mv rm systemctl tar uname; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command not found: $command_name"
done

[[ "$(uname -s)" == "Linux" ]] || fail "this installer supports Linux only"
[[ "$EUID" -ne 0 ]] || fail "run this installer as the user who will run Rainforce, not as root"
case "$(uname -m)" in
  x86_64 | amd64) asset_arch=amd64 ;;
  *) fail "no prebuilt Linux bundle is available for this architecture: $(uname -m)" ;;
esac
systemctl --user show-environment >/dev/null 2>&1 ||
  fail "a logged-in systemd user session is required"
[[ ! -L "$app_dir" ]] || fail "refusing to install through a symlinked directory: $app_dir"
[[ ! -e "$app_dir" || -d "$app_dir" ]] || fail "install path is not a directory: $app_dir"
mkdir -p -- "$app_dir" "$unit_dir"
chmod 700 -- "$app_dir"

archive_tmp="$(mktemp "$app_dir/.source.XXXXXXXX.tar.gz")"
source_tmp="$(mktemp -d "$app_dir/.source.XXXXXXXX")"
binary_tmp="$(mktemp "$app_dir/.rainforce-backend.XXXXXXXX")"
unit_tmp=""
backup_tmp=""
cleanup() {
  rm -f -- "$archive_tmp" "$binary_tmp"
  [[ -z "$source_tmp" ]] || rm -rf -- "$source_tmp"
  [[ -z "$unit_tmp" ]] || rm -f -- "$unit_tmp"
  [[ -z "$backup_tmp" || ! -d "$backup_tmp" || -d "$source_dir" ]] ||
    mv -- "$backup_tmp" "$source_dir"
}
trap cleanup EXIT

curl --fail --silent --show-error --location --retry 3 \
  "$release_download/rainforce-linux-$asset_arch.tar.gz" --output "$archive_tmp" ||
  fail "could not download the prebuilt Rainforce release for Linux $asset_arch"
tar -xzf "$archive_tmp" -C "$source_tmp" ||
  fail "could not unpack the prebuilt Rainforce release"
[[ -x "$source_tmp/rainforce-backend" ]] ||
  fail "release bundle is missing the Go backend executable"
[[ -f "$source_tmp/frontend/dist/server/entry.mjs" ]] ||
  fail "release bundle is missing the built frontend"
[[ -x "$source_tmp/node" ]] ||
  fail "release bundle is missing its Node.js runtime"
[[ -x "$source_tmp/postgresql/bin/postgres" ]] ||
  fail "release bundle is missing the PostgreSQL server"
[[ -x "$source_tmp/postgresql/bin/initdb" ]] ||
  fail "release bundle is missing PostgreSQL initialization tools"
[[ -f "$source_tmp/LICENSE-node.txt" ]] ||
  fail "release bundle is missing the Node.js license"
[[ -f "$source_tmp/content-seed.json" ]] ||
  fail "release bundle is missing the content seed"
[[ -f "$source_tmp/.env.example" ]] ||
  fail "release bundle is missing the environment template"
[[ -f "$source_tmp/scripts/serve-installed.sh" ]] ||
  fail "release bundle is missing the service runner"
[[ -f "$source_tmp/scripts/migrate-postgres.sh" ]] ||
  fail "release bundle is missing the PostgreSQL data migration tool"
[[ -x "$source_tmp/postgresql-migration/17/bin/pg_dumpall" ]] ||
  fail "release bundle is missing PostgreSQL 17 migration tools"

[[ ! -L "$env_file" ]] || fail "refusing to write through a symlinked environment file: $env_file"
if [[ ! -e "$env_file" ]]; then
  umask 077
  cp -- "$source_tmp/.env.example" "$env_file"
elif [[ ! -f "$env_file" ]]; then
  fail "environment path is not a regular file: $env_file"
fi

set_env_value() {
  local key=$1
  local value=$2
  local found=false
  local line
  local temp
  temp="$(mktemp "$app_dir/.env.XXXXXXXX")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$key="* ]]; then
      printf '%s=%s\n' "$key" "$value" >>"$temp"
      found=true
    else
      printf '%s\n' "$line" >>"$temp"
    fi
  done <"$env_file"
  [[ "$found" == true ]] || printf '%s=%s\n' "$key" "$value" >>"$temp"
  chmod 600 -- "$temp"
  mv -f -- "$temp" "$env_file"
}

set_env_default() {
  local key=$1
  local value=$2
  local found=false
  local line
  local temp
  temp="$(mktemp "$app_dir/.env.XXXXXXXX")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$key="* ]]; then
      if [[ "$found" == false && -n "${line#*=}" ]]; then
        printf '%s\n' "$line" >>"$temp"
        found=true
      fi
    else
      printf '%s\n' "$line" >>"$temp"
    fi
  done <"$env_file"
  if [[ "$found" == false ]]; then
    printf '%s=%s\n' "$key" "$value" >>"$temp"
  fi
  chmod 600 -- "$temp"
  mv -f -- "$temp" "$env_file"
}

env_file_value() {
  local key=$1
  local line
  local value=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$key="* ]]; then
      value="${line#*=}"
    fi
  done <"$env_file"
  printf '%s' "$value"
}

legacy_backend_host="${GO_API_HOST:-$(env_file_value GO_API_HOST)}"
legacy_backend_port="${GO_API_PORT:-$(env_file_value GO_API_PORT)}"
legacy_backend_url="${API_INTERNAL_URL:-$(env_file_value API_INTERNAL_URL)}"
configured_backend_port="${GO_BACKEND_PORT:-$(env_file_value GO_BACKEND_PORT)}"
if [[ -z "$configured_backend_port" ]]; then
  configured_backend_port="${legacy_backend_port:-8080}"
fi

set_env_default GO_BACKEND_HOST "${GO_BACKEND_HOST:-${legacy_backend_host:-127.0.0.1}}"
set_env_default GO_BACKEND_PORT "${GO_BACKEND_PORT:-${legacy_backend_port:-8080}}"
set_env_default GO_BACKEND_URL "${GO_BACKEND_URL:-${legacy_backend_url:-http://127.0.0.1:$configured_backend_port}}"
set_env_default FRONTEND_HOST "${FRONTEND_HOST:-127.0.0.1}"
set_env_default FRONTEND_PORT "${FRONTEND_PORT:-4173}"
set_env_default PUBLIC_APP_URL "${PUBLIC_APP_URL:-http://127.0.0.1:${FRONTEND_PORT:-4173}}"
if [[ -n "${DATABASE_URL:-}" ]]; then
  set_env_value DATABASE_URL "$DATABASE_URL"
fi
chmod 600 -- "$env_file"

if [[ -f "$unit_file" ]]; then
  systemctl --user disable --now rainforce.service ||
    fail "could not stop the existing Rainforce service"
fi

[[ ! -L "$source_dir" ]] || fail "refusing to replace a symlinked source directory: $source_dir"
if [[ -d "$source_dir" ]]; then
  backup_tmp="$(mktemp -d "$app_dir/.source-backup.XXXXXXXX")"
  rmdir -- "$backup_tmp"
  mv -- "$source_dir" "$backup_tmp" ||
    fail "could not move the existing Rainforce source"
fi
if ! mv -- "$source_tmp" "$source_dir"; then
  [[ -z "$backup_tmp" ]] || mv -- "$backup_tmp" "$source_dir"
  fail "could not install the new Rainforce source"
fi
source_tmp=""

database_url_in_env="$(env_file_value DATABASE_URL)"
if [[ -s "$postgres_data_dir/PG_VERSION" ]] &&
  { [[ -z "$database_url_in_env" ]] || [[ "$database_url_in_env" == "$example_database_url" ]]; }; then
  if ! bash "$source_dir/scripts/migrate-postgres.sh" \
    "$source_dir/postgresql-migration/17" \
    "$source_dir/postgresql" \
    "$postgres_data_dir"; then
    if [[ -n "$backup_tmp" && -d "$backup_tmp" ]]; then
      rm -rf -- "$source_dir"
      mv -- "$backup_tmp" "$source_dir"
      backup_tmp=""
      if [[ -f "$unit_file" ]]; then
        systemctl --user enable --now rainforce.service ||
          printf 'Rainforce installer: could not restart the previous service; its PostgreSQL data remains unchanged\n' >&2
      fi
    fi
    fail "PostgreSQL upgrade failed; existing data was preserved. Review the migration output before retrying."
  fi
fi

cp -- "$source_dir/rainforce-backend" "$binary_tmp"
chmod 755 -- "$binary_tmp"
mv -f -- "$binary_tmp" "$app_dir/rainforce-backend"
cp -- "$source_dir/content-seed.json" "$app_dir/content-seed.json"

systemd_quote() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//%/%%}
  printf '"%s"' "$value"
}

unit_tmp="$(mktemp "$unit_dir/.rainforce.service.XXXXXXXX")"
cat >"$unit_tmp" <<EOF
[Unit]
Description=Rainforce learning application
After=default.target

[Service]
Type=simple
WorkingDirectory=$(systemd_quote "$app_dir")
EnvironmentFile=$(systemd_quote "$env_file")
ExecStart=$(systemd_quote "$source_dir/scripts/serve-installed.sh") $(systemd_quote "$app_dir")
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
chmod 600 -- "$unit_tmp"
mv -f -- "$unit_tmp" "$unit_file"
unit_tmp=""

systemctl --user daemon-reload ||
  fail "could not reload the systemd user manager"
systemctl --user enable --now rainforce.service ||
  fail "could not start rainforce.service; check the local PostgreSQL connection in $env_file"

printf 'Waiting for Rainforce at http://127.0.0.1:4173'
healthy=false
for _ in $(seq 1 60); do
  database_status=""
  if curl --fail --silent --max-time 3 http://127.0.0.1:4173/ >/dev/null 2>&1 &&
    curl --fail --silent --max-time 3 http://127.0.0.1:4173/api/health >/dev/null 2>&1 &&
    database_status="$(curl --fail --silent --max-time 3 http://127.0.0.1:4173/api/data/inspect 2>/dev/null)" &&
    [[ "$database_status" == *"PostgreSQL 19.0"* ]]; then
    healthy=true
    break
  fi
  printf '.'
  sleep 2
done
printf '\n'
[[ "$healthy" == true ]] ||
  fail "Rainforce did not become healthy; inspect: systemctl --user status rainforce.service"

if [[ -n "$backup_tmp" && -d "$backup_tmp" ]]; then
  rm -rf -- "$backup_tmp"
  backup_tmp=""
fi

printf 'Rainforce is running at http://127.0.0.1:4173\n'
printf 'Update by rerunning the install command. PostgreSQL 17 data backups are retained separately.\n'
