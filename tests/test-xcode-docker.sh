#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_BASE="${CODEXSHELL_DOCKER_TEST_ROOT:-${TMPDIR:-/tmp}}"
[[ "$TEST_BASE" == /* && -d "$TEST_BASE" ]] || { printf 'Docker test root must be an existing absolute directory.\n' >&2; exit 2; }
TEST_TEMP="$(mktemp -d "$TEST_BASE/codexshell-xcode-docker.XXXXXXXX")"
SESSION="$TEST_TEMP/session"
DOCKER_TEST_BASE="${CODEXSHELL_DOCKER_TEST_SOURCE_ROOT:-$TEST_BASE}"
[[ "$DOCKER_TEST_BASE" == /* ]] || { printf 'Docker test source root must be absolute.\n' >&2; exit 2; }
DOCKER_SESSION="$DOCKER_TEST_BASE/${TEST_TEMP##*/}/session"
BRIDGE_HOST="${CODEXSHELL_DOCKER_TEST_HOST:-host.docker.internal}"
[[ "$BRIDGE_HOST" == host.docker.internal || "$BRIDGE_HOST" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { printf 'Docker test bridge host is invalid.\n' >&2; exit 2; }
TOOLS="$TEST_TEMP/tools"
BRIDGE_PID=''

cleanup() {
  if [[ -n "$BRIDGE_PID" ]] && kill -0 "$BRIDGE_PID" 2>/dev/null; then
    python3 "$ROOT/scripts/platform/macos/xcode-bridge.py" --session "$SESSION" --control stop >/dev/null 2>&1 || true
    wait "$BRIDGE_PID" 2>/dev/null || true
  fi
  rm -rf -- "$TEST_TEMP"
}
trap cleanup EXIT INT TERM HUP

command -v docker >/dev/null 2>&1 || { printf 'Docker is required for the Xcode bridge integration test.\n' >&2; exit 1; }
docker info >/dev/null 2>&1 || { printf 'Docker daemon is unavailable for the Xcode bridge integration test.\n' >&2; exit 1; }
TRUE_PATH="$(type -P true)"
[[ -n "$TRUE_PATH" && -x "$TRUE_PATH" ]] || { printf 'External true executable is required for the Xcode bridge integration test.\n' >&2; exit 1; }
mkdir -m 0700 "$SESSION"
mkdir "$TOOLS"
cp "$TRUE_PATH" "$TOOLS/xcodebuild"
cp "$TRUE_PATH" "$TOOLS/xcrun"
chmod 0755 "$TOOLS/xcodebuild" "$TOOLS/xcrun"

python3 "$ROOT/scripts/platform/macos/xcode-bridge.py" --session "$SESSION" \
  --bind 0.0.0.0 --tool-root "$TOOLS" >"$TEST_TEMP/bridge.log" 2>&1 &
BRIDGE_PID=$!

port=''
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50; do
  if [[ -f "$SESSION/manifest.json" ]]; then
    port="$(python3 "$ROOT/scripts/platform/macos/xcode-bridge.py" --session "$SESSION" --control health 2>/dev/null || true)"
    [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && break
  fi
  kill -0 "$BRIDGE_PID" 2>/dev/null || break
  sleep 0.1
done
if [[ ! "$port" =~ ^[1-9][0-9]{0,4}$ ]] || ((port > 65535)); then
  sed -n '1,20p' "$TEST_TEMP/bridge.log" >&2
  printf 'Xcode bridge did not become ready.\n' >&2
  exit 1
fi

timeout 20 docker run --rm --cap-drop ALL --cap-add DAC_OVERRIDE \
  --security-opt no-new-privileges \
  --mount "type=bind,source=$DOCKER_SESSION,target=/run/codexshell-xcode,readonly" \
  --env CODEXSHELL_XCODE=1 \
  --env "CODEXSHELL_XCODE_HOST=$BRIDGE_HOST" \
  --env "CODEXSHELL_XCODE_PORT=$port" \
  --env FIREWALL_MODE=disabled \
  --env CODEXSHELL_XCODE_PREFLIGHT=1 \
  codexshell:local

python3 "$ROOT/scripts/platform/macos/xcode-bridge.py" --session "$SESSION" --control stop >/dev/null
wait "$BRIDGE_PID"
BRIDGE_PID=''
printf 'Xcode Docker bridge integration passed.\n'
