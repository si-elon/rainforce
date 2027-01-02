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
grep -Fq 'github.com/si-elon/rainforce/archive/refs/heads/main.tar.gz' "$repo_root/scripts/install.sh" ||
  fail "installer does not install from source"

printf 'Local setup tests passed.\n'
