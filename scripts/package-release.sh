#!/usr/bin/env bash
set -Eeuo pipefail

readonly repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly bundle="$RUNNER_TEMP/rainforce-amd64"
readonly archive="$RUNNER_TEMP/rainforce-linux-amd64.tar.gz"
readonly postgres_archive="$RUNNER_TEMP/postgresql-17.11.1-x86_64-unknown-linux-gnu.tar.gz"
readonly postgres_url="https://github.com/theseus-rs/postgresql-binaries/releases/download/17.11.1/postgresql-17.11.1-x86_64-unknown-linux-gnu.tar.gz"
readonly postgres_sha256="aa8e2e97574bd789119ac01f1dddcd7a038c84e5c308d7b753018618258f0fbd"
readonly smoke_app="$RUNNER_TEMP/rainforce-smoke"
smoke_pid=""

cd "$repo_root/backend"

cleanup_smoke() {
  if [[ -n "$smoke_pid" ]]; then
    kill "$smoke_pid" 2>/dev/null || true
    wait "$smoke_pid" 2>/dev/null || true
    smoke_pid=""
  fi
}
trap cleanup_smoke EXIT

mkdir -p "$bundle/frontend" "$bundle/scripts"
cp -R "$repo_root/frontend/dist" "$bundle/frontend/dist"
cp -R "$repo_root/frontend/node_modules" "$bundle/frontend/node_modules"
cp "$repo_root/frontend/content-seed.json" "$bundle/content-seed.json"
cp "$repo_root/.env.example" "$bundle/.env.example"
cp "$repo_root/scripts/serve-installed.sh" "$bundle/scripts/serve-installed.sh"

node_bin="$(command -v node)"
node_root="$(cd "$(dirname "$node_bin")/.." && pwd)"
cp "$node_bin" "$bundle/node"
if [[ -f "$node_root/LICENSE" ]]; then
  cp "$node_root/LICENSE" "$bundle/LICENSE-node.txt"
else
  node_version="$(node --version)"
  curl --fail --silent --show-error --location --retry 3 \
    "https://raw.githubusercontent.com/nodejs/node/$node_version/LICENSE" \
    --output "$bundle/LICENSE-node.txt"
fi

curl --fail --silent --show-error --location --retry 3 \
  "$postgres_url" --output "$postgres_archive"
printf '%s  %s\n' "$postgres_sha256" "$postgres_archive" |
  sha256sum --check --status
mkdir -p "$bundle/postgresql"
tar -xzf "$postgres_archive" -C "$bundle/postgresql" --strip-components=1
for command_name in postgres initdb pg_ctl psql createdb createuser; do
  [[ -x "$bundle/postgresql/bin/$command_name" ]]
done

CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  go build -trimpath -o "$bundle/rainforce-api" ./cmd/rainforce-api
chmod 755 "$bundle/node" "$bundle/rainforce-api" "$bundle/scripts/serve-installed.sh"
tar -C "$bundle" -czf "$archive" .

mkdir -p "$smoke_app/source"
cp -R "$bundle/." "$smoke_app/source/"
cp "$bundle/rainforce-api" "$smoke_app/rainforce-api"
cp "$bundle/content-seed.json" "$smoke_app/content-seed.json"
if [[ "$EUID" -eq 0 ]]; then
  command -v runuser >/dev/null 2>&1
  mkdir -p "$RUNNER_TEMP/rainforce-data"
  chown -R nobody "$smoke_app" "$RUNNER_TEMP/rainforce-data"
  runuser -u nobody -- env -u DATABASE_URL HOME="$RUNNER_TEMP" \
    "$smoke_app/source/scripts/serve-installed.sh" "$smoke_app" \
    >"$RUNNER_TEMP/rainforce-smoke.log" 2>&1 &
else
  env -u DATABASE_URL "$smoke_app/source/scripts/serve-installed.sh" "$smoke_app" \
    >"$RUNNER_TEMP/rainforce-smoke.log" 2>&1 &
fi
smoke_pid=$!
for _ in $(seq 1 60); do
  if curl --fail --silent http://127.0.0.1:4173/ >/dev/null &&
    curl --fail --silent http://127.0.0.1:4173/api/health >/dev/null; then
    cleanup_smoke
    exit 0
  fi
  if ! kill -0 "$smoke_pid" 2>/dev/null; then
    cat "$RUNNER_TEMP/rainforce-smoke.log"
    exit 1
  fi
  sleep 2
done

cat "$RUNNER_TEMP/rainforce-smoke.log"
exit 1
