#!/usr/bin/env bash
set -Eeuo pipefail

readonly repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly runner_temp="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
mkdir -p "$runner_temp"
readonly work_root="$(mktemp -d "$runner_temp/rainforce-package.XXXXXXXX")"
readonly bundle="$work_root/rainforce-amd64"
readonly archive="$runner_temp/rainforce-linux-amd64.tar.gz"
readonly postgres_archive="$runner_temp/postgresql-19.0.0-x86_64-unknown-linux-gnu.tar.gz"
readonly postgres_url="https://github.com/theseus-rs/postgresql-binaries/releases/download/19.0.0/postgresql-19.0.0-x86_64-unknown-linux-gnu.tar.gz"
readonly postgres_sha256="ec7044fb9e2f1126383a869e463c8028d403d161c6a4a88501f43ca64112b623"
readonly migration_postgres_archive="$runner_temp/postgresql-17.11.1-x86_64-unknown-linux-gnu.tar.gz"
readonly migration_postgres_url="https://github.com/theseus-rs/postgresql-binaries/releases/download/17.11.1/postgresql-17.11.1-x86_64-unknown-linux-gnu.tar.gz"
readonly migration_postgres_sha256="aa8e2e97574bd789119ac01f1dddcd7a038c84e5c308d7b753018618258f0fbd"
readonly smoke_app="$work_root/rainforce-smoke"
readonly migration_test_root="$work_root/rainforce-pg-migration-test"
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

mkdir -p "$bundle/frontend" "$bundle/scripts" "$bundle/postgresql" "$bundle/postgresql-migration/17"
mkdir -p "$migration_test_root"
cp -R "$repo_root/frontend/dist" "$bundle/frontend/dist"
cp -R "$repo_root/frontend/node_modules" "$bundle/frontend/node_modules"
cp "$repo_root/frontend/content-seed.json" "$bundle/content-seed.json"
cp "$repo_root/.env.example" "$bundle/.env.example"
cp "$repo_root/scripts/serve-installed.sh" "$bundle/scripts/serve-installed.sh"
cp "$repo_root/scripts/migrate-postgres.sh" "$bundle/scripts/migrate-postgres.sh"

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
tar -xzf "$postgres_archive" -C "$bundle/postgresql" --strip-components=1
curl --fail --silent --show-error --location --retry 3 \
  "$migration_postgres_url" --output "$migration_postgres_archive"
printf '%s  %s\n' "$migration_postgres_sha256" "$migration_postgres_archive" |
  sha256sum --check --status
tar -xzf "$migration_postgres_archive" \
  -C "$bundle/postgresql-migration/17" --strip-components=1
for command_name in postgres initdb pg_ctl psql createdb createuser pg_dumpall; do
  [[ -x "$bundle/postgresql/bin/$command_name" ]]
  [[ -x "$bundle/postgresql-migration/17/bin/$command_name" ]]
done
chmod 755 "$bundle/scripts/migrate-postgres.sh"

CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  go build -trimpath -o "$bundle/rainforce-backend" ./cmd/rainforce-api
chmod 755 "$bundle/node" "$bundle/rainforce-backend" "$bundle/scripts/serve-installed.sh"
tar -C "$bundle" -czf "$archive" .

if [[ "$EUID" -eq 0 ]]; then
  chown -R nobody:nogroup "$migration_test_root"
  chown nobody:nogroup "$work_root"
  runuser -u nobody -- bash "$repo_root/scripts/test-postgres-migration.sh" \
    "$bundle/postgresql-migration/17" "$bundle/postgresql" "$migration_test_root" \
    "$bundle/scripts/migrate-postgres.sh"
else
  bash "$repo_root/scripts/test-postgres-migration.sh" \
    "$bundle/postgresql-migration/17" "$bundle/postgresql" "$migration_test_root" \
    "$bundle/scripts/migrate-postgres.sh"
fi

mkdir -p "$smoke_app/source"
cp -R "$bundle/." "$smoke_app/source/"
cp "$bundle/rainforce-backend" "$smoke_app/rainforce-backend"
cp "$bundle/content-seed.json" "$smoke_app/content-seed.json"
if [[ "$EUID" -eq 0 ]]; then
  command -v runuser >/dev/null 2>&1
  mkdir -p "$work_root/rainforce-data"
  chown -R nobody:nogroup "$smoke_app" "$work_root/rainforce-data"
  runuser -u nobody -- env -u DATABASE_URL HOME="$work_root" \
    "$smoke_app/source/scripts/serve-installed.sh" "$smoke_app" \
    >"$runner_temp/rainforce-smoke.log" 2>&1 &
else
  env -u DATABASE_URL "$smoke_app/source/scripts/serve-installed.sh" "$smoke_app" \
    >"$runner_temp/rainforce-smoke.log" 2>&1 &
fi
smoke_pid=$!
for _ in $(seq 1 60); do
  if curl --fail --silent http://127.0.0.1:4173/ >/dev/null &&
    curl --fail --silent http://127.0.0.1:4173/api/health >/dev/null &&
    curl --fail --silent --output "$work_root/home.html" http://127.0.0.1:4173/ &&
    grep -Fq "Your study workspace" "$work_root/home.html" &&
    curl --fail --silent --output "$work_root/database.json" http://127.0.0.1:4173/api/data/inspect &&
    grep -Fq "PostgreSQL 19.0" "$work_root/database.json"; then
    cleanup_smoke
    rm -rf -- "$work_root"
    exit 0
  fi
  if ! kill -0 "$smoke_pid" 2>/dev/null; then
    cat "$runner_temp/rainforce-smoke.log"
    exit 1
  fi
  sleep 2
done

cat "$runner_temp/rainforce-smoke.log"
exit 1
