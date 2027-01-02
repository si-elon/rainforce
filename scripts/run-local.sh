#!/usr/bin/env bash
set -Eeuo pipefail

readonly repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ -f "$repo_root/.env" ]]; then
  set -a
  source "$repo_root/.env"
  set +a
fi

export GO_BACKEND_HOST="${GO_BACKEND_HOST:-${GO_API_HOST:-127.0.0.1}}"
export GO_BACKEND_PORT="${GO_BACKEND_PORT:-${GO_API_PORT:-8080}}"
export GO_BACKEND_URL="${GO_BACKEND_URL:-http://127.0.0.1:$GO_BACKEND_PORT}"
export FRONTEND_HOST="${FRONTEND_HOST:-127.0.0.1}"
export FRONTEND_PORT="${FRONTEND_PORT:-4173}"
export PUBLIC_APP_URL="${PUBLIC_APP_URL:-http://127.0.0.1:$FRONTEND_PORT}"
readonly seed_file="$repo_root/frontend/content-seed.json"
export RAINFORCE_CONTENT_SEED="$seed_file"

for command_name in go node npm; do
  command -v "$command_name" >/dev/null 2>&1 || {
    printf 'Rainforce local runner: required command not found: %s\n' "$command_name" >&2
    exit 1
  }
done

[[ -d "$repo_root/frontend/node_modules" ]] || {
  printf 'Rainforce local runner: frontend dependencies are missing; run npm ci in frontend/ first\n' >&2
  exit 1
}

if [[ ! -s "$seed_file" ]]; then
  RAINFORCE_CONTENT_DIR="$repo_root/rainforce/data" \
    node --experimental-strip-types "$repo_root/frontend/scripts/export-content.mjs"
fi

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
}
trap stop_services EXIT INT TERM

(cd "$repo_root/backend" && exec go run ./cmd/rainforce-api) &
api_pid=$!
(cd "$repo_root/frontend" && exec npm run dev -- --host "$FRONTEND_HOST" --port "$FRONTEND_PORT") &
frontend_pid=$!

printf 'Rainforce is starting at %s\n' "$PUBLIC_APP_URL"
wait -n "$api_pid" "$frontend_pid"
