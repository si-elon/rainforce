#!/usr/bin/env bash
set -Eeuo pipefail

readonly app_dir="${1:?usage: serve-installed.sh APP_DIR}"
readonly source_dir="$app_dir/source"

export GO_API_HOST="${GO_API_HOST:-127.0.0.1}"
export GO_API_PORT="${GO_API_PORT:-8080}"
export FRONTEND_HOST="${FRONTEND_HOST:-127.0.0.1}"
export FRONTEND_PORT="${FRONTEND_PORT:-4173}"
export PUBLIC_APP_URL="${PUBLIC_APP_URL:-http://127.0.0.1:$FRONTEND_PORT}"
export API_INTERNAL_URL="${API_INTERNAL_URL:-http://127.0.0.1:$GO_API_PORT}"
export RAINFORCE_CONTENT_SEED="$app_dir/content-seed.json"
export HOST="$FRONTEND_HOST"
export PORT="$FRONTEND_PORT"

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

"$app_dir/rainforce-api" &
api_pid=$!
(cd "$source_dir/frontend" && exec node ./dist/server/entry.mjs) &
frontend_pid=$!

wait -n "$api_pid" "$frontend_pid"
