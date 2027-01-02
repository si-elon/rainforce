#!/usr/bin/env bash
set -Eeuo pipefail

readonly data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
readonly config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
readonly app_dir="$data_home/rainforce"
readonly unit_dir="$config_home/systemd/user"

fail() {
  printf 'Rainforce uninstaller: %s\n' "$*" >&2
  exit 1
}

if ! { : </dev/tty; } 2>/dev/null; then
  fail "run this command from a terminal; no files or services were changed"
fi

printf '%s\n' \
  'This permanently deletes Rainforce application data, including the PostgreSQL volume,' \
  'and removes known legacy SQLite data. No backup will be created.' \
  'Type yes to continue: ' >/dev/tty
IFS= read -r confirmation </dev/tty ||
  fail "could not read confirmation; no files or services were changed"
[[ "$confirmation" == "yes" ]] || {
  printf 'Cancelled; Rainforce was not changed.\n'
  exit 0
}

[[ "$(uname -s)" == "Linux" ]] || fail "this uninstaller supports Linux only"
command -v systemctl >/dev/null 2>&1 ||
  fail "required command not found: systemctl"
systemctl --user show-environment >/dev/null 2>&1 ||
  fail "a logged-in systemd user session is required"
[[ ! -L "$app_dir" ]] || fail "refusing to remove a symlinked path: $app_dir"

docker_available=false
if command -v docker >/dev/null 2>&1 &&
  docker info >/dev/null 2>&1 &&
  docker compose version >/dev/null 2>&1; then
  docker_available=true
else
  current_compose_install=false
  [[ ! -f "$app_dir/compose.yaml" ]] || current_compose_install=true
  if [[ -f "$unit_dir/rainforce.service" ]] &&
    grep -Fq 'docker compose' "$unit_dir/rainforce.service"; then
    current_compose_install=true
  fi
  [[ "$current_compose_install" == false ]] ||
    fail "the current Compose installation needs a working Docker daemon; no files were removed"
fi

for service in rainforce.service sat-command-center.service; do
  if [[ -f "$unit_dir/$service" ]]; then
    systemctl --user disable --now "$service" ||
      fail "could not stop the user service: $service"
    rm -f -- "$unit_dir/$service"
  fi
done
systemctl --user daemon-reload ||
  fail "could not reload the systemd user manager"

remove_docker_resources() {
  containers_output="$(
    docker container ls --all --quiet \
      --filter label=com.docker.compose.project=rainforce
  )" || fail "could not list Rainforce containers"
  containers=()
  if [[ -n "$containers_output" ]]; then
    mapfile -t containers <<<"$containers_output"
  fi
  if ((${#containers[@]})); then
    docker container rm --force "${containers[@]}" ||
      fail "could not remove all Rainforce containers"
  fi

  networks_output="$(
    docker network ls --quiet \
      --filter label=com.docker.compose.project=rainforce
  )" || fail "could not list Rainforce networks"
  networks=()
  if [[ -n "$networks_output" ]]; then
    mapfile -t networks <<<"$networks_output"
  fi
  if ((${#networks[@]})); then
    docker network rm "${networks[@]}" ||
      fail "could not remove all Rainforce networks"
  fi

  volumes_output="$(
    docker volume ls --quiet \
      --filter label=com.docker.compose.project=rainforce \
      --filter label=com.docker.compose.volume=rainforce_postgres_data
  )" || fail "could not list Rainforce PostgreSQL volumes"
  volumes=()
  if [[ -n "$volumes_output" ]]; then
    mapfile -t volumes <<<"$volumes_output"
  fi
  if ((${#volumes[@]})); then
    docker volume rm "${volumes[@]}" ||
      fail "could not remove Rainforce's PostgreSQL volume"
  fi

  image_cleanup_failed=false
  for image in \
    ghcr.io/si-elon/rainforce-api:main \
    ghcr.io/si-elon/rainforce-frontend:main; do
    if docker image inspect "$image" >/dev/null 2>&1; then
      if ! docker image rm "$image"; then
        image_cleanup_failed=true
      fi
    fi
  done
}

image_cleanup_failed=false
if [[ "$docker_available" == true ]]; then
  remove_docker_resources
fi

rm -rf -- "$app_dir" "$data_home/sat-command-center"
if [[ "$docker_available" == true ]]; then
  printf 'Rainforce services, containers, data, and local files were removed. Docker was kept.\n'
else
  printf 'Legacy Rainforce services and local data were removed; Docker resources could not be inspected.\n'
fi
if [[ "$image_cleanup_failed" == true ]]; then
  printf 'Some Rainforce image tags remain because Docker reports they are in use elsewhere.\n' >&2
  exit 1
fi
