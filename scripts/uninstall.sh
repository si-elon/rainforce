#!/usr/bin/env bash
set -Eeuo pipefail

readonly data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
readonly config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
readonly app_dir="$data_home/rainforce"
readonly unit_dir="$config_home/systemd/user"
readonly unit_file="$unit_dir/rainforce.service"

fail() {
  printf 'Rainforce uninstaller: %s\n' "$*" >&2
  exit 1
}

if ! { : </dev/tty; } 2>/dev/null; then
  fail "run this command from a terminal; no files or services were changed"
fi

printf '%s\n' \
  'This removes Rainforce locally installed files and its user service.' \
  'Your PostgreSQL database and all unrelated system resources will be kept.' \
  'The bundled database is stored separately under XDG_DATA_HOME/rainforce-data.' \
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

if [[ -f "$unit_file" ]]; then
  systemctl --user disable --now rainforce.service ||
    fail "could not stop the Rainforce user service"
  rm -f -- "$unit_file"
fi
systemctl --user daemon-reload ||
  fail "could not reload the systemd user manager"
rm -rf -- "$app_dir"

printf 'Rainforce service and local installation were removed. PostgreSQL data was kept.\n'
