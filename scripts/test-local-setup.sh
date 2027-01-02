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
grep -Fq 'rainforce-linux-amd64.tar.gz' "$repo_root/.github/workflows/release.yml" ||
  fail "release workflow does not package the amd64 bundle"
if grep -Eiq 'arm64|aarch64' \
  "$repo_root/README.md" \
  "$repo_root/scripts/install.sh" \
  "$repo_root/.github/workflows/release.yml"; then
  fail "release setup still contains ARM64 support"
fi

printf 'Local setup tests passed.\n'
