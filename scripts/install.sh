#!/usr/bin/env bash
set -Eeuo pipefail

readonly raw_main="https://raw.githubusercontent.com/si-elon/rainforce/main"
readonly data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
readonly config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
readonly app_dir="$data_home/rainforce"
readonly unit_dir="$config_home/systemd/user"
readonly env_file="$app_dir/.env"
readonly compose_file="$app_dir/compose.yaml"
readonly unit_file="$unit_dir/rainforce.service"

fail() {
  printf 'Rainforce installer: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "required command not found: $1"
}

for command_name in curl docker systemctl grep od sed tr xdg-open; do
  require_command "$command_name"
done

[[ "$(uname -s)" == "Linux" ]] || fail "this installer supports Linux only"
systemctl --user show-environment >/dev/null 2>&1 ||
  fail "a logged-in systemd user session is required"
docker compose version >/dev/null 2>&1 ||
  fail "Docker Compose v2 is required; install Docker Engine with the Compose plugin first"
docker info >/dev/null 2>&1 ||
  fail "the Docker daemon is unavailable to this user"

[[ ! -L "$app_dir" ]] || fail "refusing to install through a symlinked directory: $app_dir"
[[ ! -e "$app_dir" || -d "$app_dir" ]] || fail "install path is not a directory: $app_dir"
mkdir -p -- "$app_dir" "$unit_dir"
chmod 700 -- "$app_dir"

compose_tmp="$(mktemp "$app_dir/.compose.XXXXXXXX")"
env_template_tmp="$(mktemp "$app_dir/.env-template.XXXXXXXX")"
unit_tmp=""
cleanup() {
  rm -f -- "$compose_tmp" "$env_template_tmp"
  [[ -z "$unit_tmp" ]] || rm -f -- "$unit_tmp"
}
trap cleanup EXIT

curl --fail --silent --show-error --location --retry 3 \
  "$raw_main/compose.yaml" --output "$compose_tmp" ||
  fail "could not download the current Compose configuration"
[[ -s "$compose_tmp" ]] || fail "downloaded Compose configuration is empty"
curl --fail --silent --show-error --location --retry 3 \
  "$raw_main/.env.example" --output "$env_template_tmp" ||
  fail "could not download the current environment template"
[[ -s "$env_template_tmp" ]] || fail "downloaded environment template is empty"
mv -f -- "$compose_tmp" "$compose_file"
chmod 600 -- "$compose_file"

if [[ -L "$env_file" ]]; then
  fail "refusing to write through a symlinked environment file: $env_file"
fi

if [[ ! -e "$env_file" ]]; then
  database_password="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
  [[ "${#database_password}" -eq 64 ]] || fail "could not generate a database password"
  for variable in POSTGRES_PASSWORD DATABASE_URL PUBLISHED_BIND_ADDRESS; do
    grep -q "^${variable}=" "$env_template_tmp" ||
      fail "environment template is missing $variable"
  done
  umask 077
  if ! sed \
    -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$database_password/" \
    -e "s#^DATABASE_URL=.*#DATABASE_URL=postgres://rainforce:$database_password@127.0.0.1:5432/rainforce?sslmode=disable#" \
    -e 's/^PUBLISHED_BIND_ADDRESS=.*/PUBLISHED_BIND_ADDRESS=127.0.0.1/' \
    "$env_template_tmp" >"$env_file"; then
    rm -f -- "$env_file"
    fail "could not generate the local environment file"
  fi
  chmod 600 -- "$env_file"
elif [[ ! -f "$env_file" ]]; then
  fail "environment path is not a regular file: $env_file"
else
  chmod 600 -- "$env_file"
fi

compose() {
  docker compose --project-name rainforce --project-directory "$app_dir" \
    --env-file "$env_file" "$@"
}

compose pull ||
  fail "could not pull Rainforce images from GHCR; verify that ghcr.io/si-elon/rainforce:main exists and allows public pulls in GitHub Packages"

for service in rainforce.service sat-command-center.service; do
  if [[ -f "$unit_dir/$service" ]]; then
    systemctl --user disable --now "$service" ||
      fail "could not stop the existing user service: $service"
  fi
done

systemd_quote() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//%/%%}
  printf '"%s"' "$value"
}

systemd_value() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value// /\\s}
  value=${value//\"/\\\"}
  value=${value//%/%%}
  printf '%s' "$value"
}

unit_tmp="$(mktemp "$unit_dir/.rainforce.service.XXXXXXXX")"
cat >"$unit_tmp" <<EOF
[Unit]
Description=Rainforce learning application
After=default.target

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$(systemd_value "$app_dir")
ExecStart=$(systemd_quote "$(command -v docker)") compose --project-name rainforce --project-directory $(systemd_quote "$app_dir") --env-file $(systemd_quote "$env_file") up --detach --no-build
ExecStop=$(systemd_quote "$(command -v docker)") compose --project-name rainforce --project-directory $(systemd_quote "$app_dir") --env-file $(systemd_quote "$env_file") stop
TimeoutStartSec=0
TimeoutStopSec=120

[Install]
WantedBy=default.target
EOF
chmod 600 -- "$unit_tmp"
mv -f -- "$unit_tmp" "$unit_file"
unit_tmp=""

systemctl --user daemon-reload ||
  fail "could not reload the systemd user manager"
systemctl --user enable --now rainforce.service ||
  fail "could not start rainforce.service"

printf 'Waiting for Rainforce health checks'
healthy=false
for _ in $(seq 1 60); do
  if curl --fail --silent --show-error --max-time 3 \
      http://127.0.0.1:4321/ >/dev/null 2>&1 &&
    curl --fail --silent --show-error --max-time 3 \
      http://127.0.0.1:4321/api/health >/dev/null 2>&1; then
    healthy=true
    break
  fi
  printf '.'
  sleep 2
done
printf '\n'
[[ "$healthy" == true ]] ||
  fail "Rainforce did not become healthy; inspect: systemctl --user status rainforce.service"

if [[ -f "$unit_dir/sat-command-center.service" ]]; then
  rm -f -- "$unit_dir/sat-command-center.service"
fi
systemctl --user daemon-reload ||
  fail "Rainforce is running, but the systemd user manager could not reload"
rm -f -- "$app_dir"/rainforce.sqlite*
rm -rf -- "$data_home/sat-command-center"

printf 'Rainforce is running at http://localhost:4321\n'
printf 'Updates keep PostgreSQL data. Re-run the install command to pull the latest main images.\n'
printf 'Uninstall and permanently remove Rainforce data with the command in the README.\n'
if ! xdg-open http://localhost:4321; then
  printf 'Rainforce started, but the browser could not be opened; visit http://localhost:4321 manually.\n' >&2
fi
