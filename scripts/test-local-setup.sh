#!/usr/bin/env bash
set -Eeuo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
fail() {
  printf 'Local setup test failed: %s\n' "$*" >&2
  exit 1
}

grep -Fq 'process.env.FRONTEND_HOST || "127.0.0.1"' "$repo_root/frontend/astro.config.mjs" ||
  fail "Astro does not default to loopback"
grep -Fq 'process.env.FRONTEND_PORT || 4173' "$repo_root/frontend/astro.config.mjs" ||
  fail "Astro does not default to port 4173"
grep -Fq 'releases/latest/download' "$repo_root/scripts/install.sh" ||
  fail "installer does not download the latest prebuilt release"
grep -Fq 'rainforce-linux-$asset_arch.tar.gz' "$repo_root/scripts/install.sh" ||
  fail "installer does not select a prebuilt bundle for its architecture"
if grep -Eq 'go build|npm ci|npm run build' "$repo_root/scripts/install.sh"; then
  fail "installer builds the application instead of installing the prebuilt release"
fi
if grep -Eiq 'arm64|aarch64' \
  "$repo_root/README.md" \
  "$repo_root/scripts/install.sh" \
  "$repo_root/.github/workflows/release.yml"; then
  fail "release setup still contains ARM64 support"
fi

test_root="$(mktemp -d)"
cleanup() {
  rm -rf -- "$test_root"
}
trap cleanup EXIT
mkdir -p \
  "$test_root/project/scripts" \
  "$test_root/project/backend" \
  "$test_root/project/frontend/node_modules" \
  "$test_root/bin"
cp "$repo_root/scripts/run-local.sh" "$test_root/project/scripts/run-local.sh"
printf 'seed\n' >"$test_root/project/frontend/content-seed.json"
cat >"$test_root/project/.env" <<'EOF'
DATABASE_URL=postgres://rainforce:test@127.0.0.1:5532/rainforce?sslmode=disable
GO_BACKEND_HOST=127.0.0.5
GO_BACKEND_PORT=8188
GO_BACKEND_URL=http://127.0.0.5:8188
FRONTEND_HOST=127.0.0.7
FRONTEND_PORT=4400
EOF
cat >"$test_root/bin/go" <<'EOF'
#!/usr/bin/env bash
printf 'Go|%s|%s|%s|%s\n' \
  "$GO_BACKEND_HOST" "$GO_BACKEND_PORT" "$GO_BACKEND_URL" "$DATABASE_URL" >>"$TEST_TRACE"
touch "$TEST_TRACE.go"
for _ in {1..100}; do
  [[ -e "$TEST_TRACE.astro" ]] && exit 0
  sleep 0.01
done
exit 1
EOF
cat >"$test_root/bin/npm" <<'EOF'
#!/usr/bin/env bash
printf 'Astro|%s|%s|%s\n' \
  "$FRONTEND_HOST" "$FRONTEND_PORT" "$GO_BACKEND_URL" >>"$TEST_TRACE"
touch "$TEST_TRACE.astro"
for _ in {1..100}; do
  [[ -e "$TEST_TRACE.go" ]] && exit 0
  sleep 0.01
done
exit 1
EOF
chmod 755 "$test_root/bin/go" "$test_root/bin/npm"
TEST_TRACE="$test_root/trace" PATH="$test_root/bin:$PATH" \
  bash "$test_root/project/scripts/run-local.sh" >/dev/null ||
  fail "local runner did not start with the supplied environment"
grep -Fqx \
  'Go|127.0.0.5|8188|http://127.0.0.5:8188|postgres://rainforce:test@127.0.0.1:5532/rainforce?sslmode=disable' \
  "$test_root/trace" ||
  { cat "$test_root/trace" >&2; fail "Go process did not receive values from .env"; }
grep -Fqx 'Astro|127.0.0.7|4400|http://127.0.0.5:8188' "$test_root/trace" ||
  { cat "$test_root/trace" >&2; fail "Astro process did not receive values from .env"; }

printf 'Local setup tests passed.\n'
