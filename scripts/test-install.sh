#!/usr/bin/env bash
set -Eeuo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
test_root="$(mktemp -d)"
trap 'rm -rf -- "$test_root"' EXIT

mock_bin="$test_root/bin"
mkdir -p -- "$mock_bin" "$test_root/home"
export HOME="$test_root/home"
export XDG_DATA_HOME="$test_root/data with spaces%"
export XDG_CONFIG_HOME="$test_root/config"
export RAINFORCE_TEST_COMPOSE="$repo_root/compose.yaml"
export RAINFORCE_TEST_ENV_TEMPLATE="$repo_root/.env.example"
export RAINFORCE_TEST_LOG="$test_root/commands.log"
export PATH="$mock_bin:/usr/bin:/bin"

cat >"$mock_bin/docker" <<'MOCK'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >>"$RAINFORCE_TEST_LOG"
if [[ "${1:-}" == info ]]; then
  [[ "${RAINFORCE_TEST_DOCKER_FAIL:-}" != info ]]
  exit
fi
if [[ "${1:-}" == compose && "${!#}" == pull ]]; then
  if [[ "${RAINFORCE_TEST_DOCKER_FAIL:-}" == pull ]]; then
    printf 'Error response from daemon: denied\n' >&2
    exit 1
  fi
  exit 0
fi
if [[ "${1:-}" == compose && "${2:-}" == version ]]; then
  exit 0
fi
if [[ "${1:-}" == container && "${2:-}" == ls ]]; then
  [[ "${RAINFORCE_TEST_DOCKER_FAIL:-}" != container-ls ]] || exit 1
  printf 'test-container\n'
elif [[ "${1:-}" == network && "${2:-}" == ls ]]; then
  printf 'test-network\n'
elif [[ "${1:-}" == volume && "${2:-}" == ls ]]; then
  printf 'test-volume\n'
elif [[ "${1:-}" == image && "${2:-}" == inspect ]]; then
  exit 0
fi
exit 0
MOCK

cat >"$mock_bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$RAINFORCE_TEST_LOG"
exit 0
MOCK

cat >"$mock_bin/curl" <<'MOCK'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"$RAINFORCE_TEST_LOG"
output=""
url=""
while (($#)); do
  if [[ "$1" == --output ]]; then
    output=$2
    shift 2
  else
    [[ "$1" != https://* ]] || url=$1
    shift
  fi
done
if [[ -n "$output" ]]; then
  if [[ "$url" == */.env.example ]]; then
    cp -- "$RAINFORCE_TEST_ENV_TEMPLATE" "$output"
  else
    cp -- "$RAINFORCE_TEST_COMPOSE" "$output"
  fi
  exit
fi
[[ "${RAINFORCE_TEST_HEALTH_FAIL:-}" != 1 ]]
MOCK

cat >"$mock_bin/xdg-open" <<'MOCK'
#!/usr/bin/env bash
printf 'xdg-open %s\n' "$*" >>"$RAINFORCE_TEST_LOG"
MOCK

cat >"$mock_bin/sleep" <<'MOCK'
#!/usr/bin/env bash
:
MOCK
chmod +x "$mock_bin"/*

fail() {
  printf 'Installer test failed: %s\n' "$*" >&2
  exit 1
}

app_dir="$XDG_DATA_HOME/rainforce"
unit_dir="$XDG_CONFIG_HOME/systemd/user"

if RAINFORCE_TEST_DOCKER_FAIL=info bash "$repo_root/scripts/install.sh" \
    >"$test_root/preflight.log" 2>&1; then
  fail "installer accepted an unavailable Docker daemon"
fi
[[ ! -e "$app_dir" ]] || fail "installer changed files before Docker preflight completed"

mkdir -p -- "$app_dir" "$unit_dir" "$XDG_DATA_HOME/sat-command-center"
touch "$app_dir/rainforce.sqlite" "$app_dir/rainforce.sqlite-wal"
touch "$XDG_DATA_HOME/sat-command-center/sat.sqlite"
touch "$unit_dir/rainforce.service" "$unit_dir/sat-command-center.service"

bash "$repo_root/scripts/install.sh" >"$test_root/install.log" 2>&1 ||
  fail "fresh install failed"
[[ -s "$app_dir/compose.yaml" ]] || fail "installer did not install Compose config"
[[ -f "$app_dir/.env" ]] || fail "installer did not create its environment"
[[ "$(stat -c '%a' "$app_dir/.env")" == 600 ]] ||
  fail "generated environment permissions are not 0600"
password="$(sed -n 's/^POSTGRES_PASSWORD=//p' "$app_dir/.env")"
[[ "$password" =~ ^[a-f0-9]{64}$ ]] || fail "database password is not URL-safe random hex"
grep -Fq "DATABASE_URL=postgres://rainforce:$password@127.0.0.1:5432/rainforce?sslmode=disable" "$app_dir/.env" ||
  fail "database URL does not target PostgreSQL inside the unified container"
grep -q '^PUBLISHED_BIND_ADDRESS=127.0.0.1$' "$app_dir/.env" ||
  fail "desktop ports are not restricted to loopback"
diff -u \
  <(sed -n 's/=.*//p' "$repo_root/.env.example" | sort) \
  <(sed -n 's/=.*//p' "$app_dir/.env" | sort) ||
  fail "generated environment keys drifted from .env.example"
[[ -f "$unit_dir/rainforce.service" ]] || fail "user service was not installed"
expected_data_home="${XDG_DATA_HOME//%/%%}"
expected_data_home="${expected_data_home// /\\s}"
grep -Fq "WorkingDirectory=$expected_data_home/rainforce" "$unit_dir/rainforce.service" ||
  fail "systemd unit did not quote the install path"
expected_docker="${mock_bin//%/%%}"
grep -Fq "ExecStart=\"$expected_docker/docker\" compose" "$unit_dir/rainforce.service" ||
  fail "systemd unit did not use the resolved Docker executable"
if command -v systemd-analyze >/dev/null 2>&1; then
  if ! systemd-analyze verify "$unit_dir/rainforce.service" \
      >"$test_root/systemd-verify.log" 2>&1; then
    cat "$test_root/systemd-verify.log" >&2
    fail "generated systemd user unit is invalid"
  fi
fi
[[ ! -e "$unit_dir/sat-command-center.service" ]] ||
  fail "legacy service file was not removed"
[[ ! -e "$app_dir/rainforce.sqlite" && ! -e "$app_dir/rainforce.sqlite-wal" ]] ||
  fail "legacy SQLite files were not removed after successful health checks"
[[ ! -e "$XDG_DATA_HOME/sat-command-center" ]] ||
  fail "legacy data directory was not removed after successful health checks"
grep -q '127.0.0.1:4321' "$test_root/commands.log" ||
  fail "installer did not open the local Rainforce URL"
grep -q '127.0.0.1:4321/api/health' "$test_root/commands.log" ||
  fail "installer did not verify application data through the frontend port"
if grep -q '127.0.0.1:8080/api/health' "$test_root/commands.log"; then
  fail "installer checked a separately published backend port"
fi
if grep -q 'compose .* build' "$test_root/commands.log"; then
  fail "installer attempted to build images locally"
fi

pull_failure_root="$test_root/pull-failure"
mkdir -p "$pull_failure_root/data" "$pull_failure_root/config"
if XDG_DATA_HOME="$pull_failure_root/data" XDG_CONFIG_HOME="$pull_failure_root/config" \
    RAINFORCE_TEST_DOCKER_FAIL=pull \
    bash "$repo_root/scripts/install.sh" >"$test_root/pull-failure.log" 2>&1; then
  fail "installer reported success when GHCR denied the image pull"
fi
grep -q 'Error response from daemon: denied' "$test_root/pull-failure.log" ||
  fail "installer hid the underlying Compose pull error"
grep -q 'verify that ghcr.io/si-elon/rainforce:main exists and allows public pulls' \
  "$test_root/pull-failure.log" ||
  fail "installer did not explain how to resolve a GHCR pull denial"

env_before="$(sha256sum "$app_dir/.env")"
bash "$repo_root/scripts/install.sh" >"$test_root/update.log" 2>&1 ||
  fail "update failed"
[[ "$(sha256sum "$app_dir/.env")" == "$env_before" ]] ||
  fail "update replaced the existing environment or database password"

failure_root="$test_root/health-failure"
mkdir -p "$failure_root/data/rainforce" "$failure_root/config/systemd/user"
touch "$failure_root/data/rainforce/rainforce.sqlite"
if XDG_DATA_HOME="$failure_root/data" XDG_CONFIG_HOME="$failure_root/config" \
    RAINFORCE_TEST_HEALTH_FAIL=1 \
    bash "$repo_root/scripts/install.sh" >"$test_root/health-failure.log" 2>&1; then
  fail "installer reported success when health checks failed"
fi
[[ -f "$failure_root/data/rainforce/rainforce.sqlite" ]] ||
  fail "installer removed legacy data before health checks succeeded"

mkdir -p -- "$XDG_DATA_HOME/sat-command-center"
touch "$app_dir/rainforce.sqlite" "$XDG_DATA_HOME/sat-command-center/sat.sqlite"
touch "$unit_dir/rainforce.service" "$unit_dir/sat-command-center.service"
if command -v setsid >/dev/null 2>&1; then
  if setsid bash "$repo_root/scripts/uninstall.sh" </dev/null \
      >"$test_root/no-tty.log" 2>&1; then
    fail "uninstaller accepted a non-interactive invocation"
  fi
  [[ -f "$app_dir/.env" && -f "$app_dir/rainforce.sqlite" ]] ||
    fail "non-interactive uninstall changed Rainforce files"
fi

command -v script >/dev/null 2>&1 || fail "util-linux script command is required for TTY tests"
printf 'no\n' | script -q -e -c "bash '$repo_root/scripts/uninstall.sh'" /dev/null \
  >"$test_root/cancel.log" 2>&1 ||
  fail "uninstaller did not return cleanly after cancellation"
[[ -f "$app_dir/.env" && -f "$app_dir/rainforce.sqlite" ]] ||
  fail "declined uninstall removed Rainforce files"

if printf 'yes\n' | RAINFORCE_TEST_DOCKER_FAIL=container-ls \
    script -q -e -c "bash '$repo_root/scripts/uninstall.sh'" /dev/null \
    >"$test_root/docker-failure.log" 2>&1; then
  fail "uninstaller accepted a failed Docker resource listing"
fi
[[ -f "$app_dir/.env" && -f "$app_dir/rainforce.sqlite" ]] ||
  fail "uninstaller removed application data after a Docker listing failure"
touch "$unit_dir/rainforce.service" "$unit_dir/sat-command-center.service"

printf 'yes\n' | script -q -e -c "bash '$repo_root/scripts/uninstall.sh'" /dev/null \
  >"$test_root/uninstall.log" 2>&1 ||
  fail "confirmed uninstall failed"
[[ ! -e "$app_dir" && ! -e "$XDG_DATA_HOME/sat-command-center" ]] ||
  fail "confirmed uninstall left Rainforce data behind"
[[ ! -e "$unit_dir/rainforce.service" && ! -e "$unit_dir/sat-command-center.service" ]] ||
  fail "confirmed uninstall left user service files behind"
grep -q 'docker volume rm test-volume' "$test_root/commands.log" ||
  fail "confirmed uninstall did not remove the Compose PostgreSQL volume"
grep -q 'docker image rm ghcr.io/si-elon/rainforce:main' "$test_root/commands.log" ||
  fail "confirmed uninstall did not remove the unified Rainforce image"

legacy_root="$test_root/legacy-only"
mkdir -p "$legacy_root/data/rainforce" "$legacy_root/data/sat-command-center" \
  "$legacy_root/config/systemd/user"
touch "$legacy_root/data/rainforce/rainforce.sqlite"
touch "$legacy_root/data/sat-command-center/sat.sqlite"
touch "$legacy_root/config/systemd/user/rainforce.service"
printf 'yes\n' | env XDG_DATA_HOME="$legacy_root/data" \
    XDG_CONFIG_HOME="$legacy_root/config" RAINFORCE_TEST_DOCKER_FAIL=info \
    script -q -e -c "bash '$repo_root/scripts/uninstall.sh'" /dev/null \
    >"$test_root/legacy-uninstall.log" 2>&1 ||
  fail "legacy-only uninstall failed"
[[ ! -e "$legacy_root/data/rainforce" && ! -e "$legacy_root/data/sat-command-center" ]] ||
  fail "legacy-only uninstall left SQLite data behind"
grep -q 'Docker resources could not be inspected' "$test_root/legacy-uninstall.log" ||
  fail "legacy-only uninstall did not report Docker resource uncertainty"

current_root="$test_root/current-without-docker"
mkdir -p "$current_root/data/rainforce" "$current_root/config/systemd/user"
cp "$repo_root/compose.yaml" "$current_root/data/rainforce/compose.yaml"
printf 'ExecStart=/usr/bin/env docker compose up\n' \
  >"$current_root/config/systemd/user/rainforce.service"
if printf 'yes\n' | env XDG_DATA_HOME="$current_root/data" \
    XDG_CONFIG_HOME="$current_root/config" RAINFORCE_TEST_DOCKER_FAIL=info \
    script -q -e -c "bash '$repo_root/scripts/uninstall.sh'" /dev/null \
    >"$test_root/current-uninstall.log" 2>&1; then
  fail "uninstaller accepted a current Compose install without Docker"
fi
[[ -f "$current_root/data/rainforce/compose.yaml" ]] ||
  fail "uninstaller removed a current install while Docker was unavailable"

printf 'Installer and uninstaller tests passed.\n'
