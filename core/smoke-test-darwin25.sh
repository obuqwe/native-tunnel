#!/usr/bin/env bash
set -euo pipefail

# Manual macOS 26 / Darwin 25 smoke test for:
#   1) dual-stack utun creation and auto_route installation;
#   2) process_path matching for /usr/bin/curl.
#
# Run with root privileges:
#   sudo ./core/smoke-test-darwin25.sh
#
# The test temporarily replaces the default routes with the TUN routes, then
# stops sing-box and verifies that the temporary utun disappears.
#
# Optional environment:
#   SING_BOX=/path/to/sing-box             binary under test
#   SMOKE_CURL_BIN=/usr/bin/curl           binary used for process_path matching
#   SMOKE_CAPTURE_PORT=49152               local capture proxy port
#   KEEP_SMOKE_ARTIFACTS=1                 keep temp config/log after exit
#   SMOKE_ALLOW_EXISTING_UTUN=1            override the active-utun safety gate
#   SMOKE_FORCE=1                          allow non-Darwin-25 hosts

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SING_BOX="${SING_BOX:-$ROOT_DIR/build/sing-box}"
CURL_BIN="${SMOKE_CURL_BIN:-/usr/bin/curl}"
NC_BIN="/usr/bin/nc"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "error: run this smoke test under sudo: sudo $0" >&2
  exit 1
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: this smoke test is for macOS only" >&2
  exit 1
fi

DARWIN_RELEASE="$(uname -r)"
DARWIN_MAJOR="${DARWIN_RELEASE%%.*}"
if [[ "$DARWIN_MAJOR" != "25" && "${SMOKE_FORCE:-0}" != "1" ]]; then
  echo "error: expected Darwin 25.x (macOS 26.x), got $DARWIN_RELEASE" >&2
  echo "       set SMOKE_FORCE=1 to override" >&2
  exit 1
fi

if [[ ! -x "$SING_BOX" ]]; then
  echo "error: sing-box binary is not executable: $SING_BOX" >&2
  echo "       run ./core/build-sing-box.sh first" >&2
  exit 1
fi
if [[ ! -x "$CURL_BIN" ]]; then
  echo "error: curl binary is not executable: $CURL_BIN" >&2
  exit 1
fi
if [[ "$CURL_BIN" == *[!A-Za-z0-9_./-]* ]]; then
  echo "error: unsupported characters in SMOKE_CURL_BIN: $CURL_BIN" >&2
  exit 1
fi
if [[ ! -x "$NC_BIN" ]]; then
  echo "error: /usr/bin/nc is required" >&2
  exit 1
fi

for command_path in /sbin/ifconfig /sbin/route /usr/bin/sw_vers; do
  if [[ ! -x "$command_path" ]]; then
    echo "error: required system command is missing: $command_path" >&2
    exit 1
  fi
done

list_utuns() {
  /sbin/ifconfig -l | tr ' ' '\n' | grep -E '^utun[0-9]+$' | sort || true
}

route_interface4() {
  /sbin/route -n get "$1" 2>/dev/null | awk '/interface:/ {print $2; exit}' || true
}

interface_has_smoke_addresses() {
  local interface_output
  interface_output="$(/sbin/ifconfig "$1" 2>/dev/null || true)"
  case "$interface_output" in
    *"inet 172.19.0.1"*) ;;
    *) return 1 ;;
  esac
  case "$interface_output" in
    *"inet6 fdfe:dcba:9876::1"*) ;;
    *) return 1 ;;
  esac
  return 0
}

port_in_use() {
  "$NC_BIN" -z 127.0.0.1 "$1" >/dev/null 2>&1
}

echo "==> Host and binary"
/usr/bin/sw_vers
echo "Kernel: $DARWIN_RELEASE $(uname -m)"
"$SING_BOX" version

EXISTING_IFACE="$(route_interface4 192.0.2.1)"
EXISTING_DEFAULT_IFACE="$(
  /sbin/route -n get default 2>/dev/null | awk '/interface:/ {print $2; exit}' || true
)"
ACTIVE_UTUN_CONFLICT=0
if [[ "$EXISTING_IFACE" == utun* || "$EXISTING_DEFAULT_IFACE" == utun* ]]; then
  ACTIVE_UTUN_CONFLICT=1
fi
if [[ "$ACTIVE_UTUN_CONFLICT" -eq 1 && "${SMOKE_ALLOW_EXISTING_UTUN:-0}" != "1" ]]; then
  echo "error: an active utun route is already present (test target: ${EXISTING_IFACE:-none}, default: ${EXISTING_DEFAULT_IFACE:-none})" >&2
  echo "       disconnect any active VPN/TUN first so this test cannot disturb it" >&2
  echo "       (SMOKE_ALLOW_EXISTING_UTUN=1 overrides this safety check)" >&2
  exit 1
fi
if [[ "$ACTIVE_UTUN_CONFLICT" -eq 1 ]]; then
  echo "warning: existing utun route detected (${EXISTING_IFACE:-none} / ${EXISTING_DEFAULT_IFACE:-none}); proceeding because SMOKE_ALLOW_EXISTING_UTUN=1" >&2
fi

if command -v pgrep >/dev/null 2>&1 && pgrep -x sing-box >/dev/null 2>&1 && [[ "${SMOKE_ALLOW_SING_BOX:-0}" != "1" ]]; then
  echo "error: another 'sing-box' process is already running" >&2
  echo "       stop it first or set SMOKE_ALLOW_SING_BOX=1" >&2
  exit 1
fi

CAPTURE_PORT="${SMOKE_CAPTURE_PORT:-$((40000 + ($$ % 10000)))}"
PORT_ATTEMPTS=0
while port_in_use "$CAPTURE_PORT"; do
  PORT_ATTEMPTS=$((PORT_ATTEMPTS + 1))
  if (( PORT_ATTEMPTS >= 20 )); then
    echo "error: could not find a free local capture port near $CAPTURE_PORT" >&2
    exit 1
  fi
  CAPTURE_PORT=$((CAPTURE_PORT + 1))
done

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nativevpn-smoke.XXXXXX")"
CONFIG_FILE="$TMP_DIR/config.json"
LOG_FILE="$TMP_DIR/sing-box.log"
CAPTURE_REQUEST_FILE="$TMP_DIR/capture-request.txt"
CAPTURE_RESPONSE_FILE="$TMP_DIR/capture-response.txt"
CAPTURE_ERROR_FILE="$TMP_DIR/capture-error.txt"
SING_PID=""
CAPTURE_PID=""

cleanup() {
  local exit_status=$?
  trap - EXIT INT TERM

  if [[ -n "$CAPTURE_PID" ]] && kill -0 "$CAPTURE_PID" 2>/dev/null; then
    kill "$CAPTURE_PID" 2>/dev/null || true
    wait "$CAPTURE_PID" 2>/dev/null || true
  fi
  if [[ -n "$SING_PID" ]] && kill -0 "$SING_PID" 2>/dev/null; then
    kill -TERM "$SING_PID" 2>/dev/null || true
    local wait_count=0
    while kill -0 "$SING_PID" 2>/dev/null && (( wait_count < 50 )); do
      sleep 0.1
      wait_count=$((wait_count + 1))
    done
    if kill -0 "$SING_PID" 2>/dev/null; then
      kill -KILL "$SING_PID" 2>/dev/null || true
    fi
    wait "$SING_PID" 2>/dev/null || true
  fi

  if [[ -d "$TMP_DIR" ]]; then
    if [[ "${KEEP_SMOKE_ARTIFACTS:-0}" == "1" ]]; then
      echo "Smoke artifacts kept at: $TMP_DIR" >&2
    else
      rm -rf -- "$TMP_DIR"
    fi
  fi

  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "level": "info",
    "timestamp": true
  },
  "inbounds": [
    {
      "type": "tun",
      "tag": "smoke-tun",
      "address": [
        "172.19.0.1/30",
        "fdfe:dcba:9876::1/126"
      ],
      "auto_route": true,
      "strict_route": true,
      "stack": "system"
    }
  ],
  "outbounds": [
    {
      "type": "http",
      "tag": "capture-proxy",
      "server": "127.0.0.1",
      "server_port": $CAPTURE_PORT,
      "bind_interface": "lo0"
    },
    {
      "type": "block",
      "tag": "blocked"
    }
  ],
  "route": {
    "auto_detect_interface": true,
    "find_process": true,
    "rules": [
      {
        "process_path": [
          "$CURL_BIN"
        ],
        "outbound": "capture-proxy"
      }
    ],
    "final": "blocked"
  }
}
EOF

echo "==> Validating generated config"
"$SING_BOX" check -c "$CONFIG_FILE"

BEFORE_UTUNS="$(list_utuns)"

echo "==> Starting sing-box"
"$SING_BOX" run -c "$CONFIG_FILE" >"$LOG_FILE" 2>&1 &
SING_PID=$!

NEW_UTUN=""
WAIT_COUNT=0
while (( WAIT_COUNT < 75 )); do
  if ! kill -0 "$SING_PID" 2>/dev/null; then
    wait "$SING_PID" 2>/dev/null || true
    SING_PID=""
    echo "error: sing-box exited before creating the TUN interface" >&2
    sed -n '1,200p' "$LOG_FILE" >&2 || true
    exit 1
  fi

  for candidate in $(list_utuns); do
    case " $BEFORE_UTUNS " in
      *" $candidate "*) continue ;;
    esac
    if interface_has_smoke_addresses "$candidate"; then
      NEW_UTUN="$candidate"
      break
    fi
  done

  if [[ -n "$NEW_UTUN" ]]; then
    ROUTE_IFACE="$(route_interface4 192.0.2.1)"
    if [[ "$ROUTE_IFACE" == "$NEW_UTUN" ]]; then
      break
    fi
    NEW_UTUN=""
  fi

  sleep 0.2
  WAIT_COUNT=$((WAIT_COUNT + 1))
done

if [[ -z "$NEW_UTUN" ]]; then
  echo "error: new dual-stack utun did not appear with the expected route" >&2
  /sbin/ifconfig -l >&2 || true
  /sbin/route -n get 192.0.2.1 >&2 || true
  sed -n '1,200p' "$LOG_FILE" >&2 || true
  exit 1
fi

echo "==> Detected $NEW_UTUN"
/sbin/ifconfig "$NEW_UTUN" | sed -n '1,12p'
/sbin/route -n get 192.0.2.1 | sed -n '1,12p'

printf 'HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 2\r\n\r\nOK' > "$CAPTURE_RESPONSE_FILE"
"$NC_BIN" -l 127.0.0.1 "$CAPTURE_PORT" < "$CAPTURE_RESPONSE_FILE" > "$CAPTURE_REQUEST_FILE" 2>"$CAPTURE_ERROR_FILE" &
CAPTURE_PID=$!
sleep 0.3
if ! kill -0 "$CAPTURE_PID" 2>/dev/null; then
  echo "error: local capture proxy failed to start" >&2
  sed -n '1,80p' "$CAPTURE_ERROR_FILE" >&2 || true
  exit 1
fi

echo "==> Testing process_path via $CURL_BIN"
set +e
CURL_OUTPUT="$(
  env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u all_proxy \
    "$CURL_BIN" \
      --noproxy '*' \
      --connect-timeout 5 \
      --max-time 10 \
      --silent \
      --show-error \
      "http://192.0.2.1/smoke" 2>&1
)"
CURL_STATUS=$?
set -e

if [[ "$CURL_STATUS" -ne 0 || "$CURL_OUTPUT" != "OK" ]]; then
  echo "error: curl through TUN/process_path failed (status=$CURL_STATUS, output='$CURL_OUTPUT')" >&2
  /sbin/route -n get 192.0.2.1 >&2 || true
  sed -n '1,200p' "$LOG_FILE" >&2 || true
  exit 1
fi

PROCESS_MATCHED=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  if grep -Fq "found process path: $CURL_BIN" "$LOG_FILE"; then
    PROCESS_MATCHED=1
    break
  fi
  sleep 0.1
done
if [[ "$PROCESS_MATCHED" -ne 1 ]]; then
  echo "error: sing-box did not log a process_path match for $CURL_BIN" >&2
  sed -n '1,200p' "$LOG_FILE" >&2 || true
  exit 1
fi

if ! grep -Fq "192.0.2.1" "$CAPTURE_REQUEST_FILE"; then
  echo "error: the local capture proxy did not receive the HTTP request" >&2
  sed -n '1,40p' "$CAPTURE_REQUEST_FILE" >&2 || true
  exit 1
fi

kill "$CAPTURE_PID" 2>/dev/null || true
wait "$CAPTURE_PID" 2>/dev/null || true
CAPTURE_PID=""

echo "==> Stopping sing-box and checking cleanup"
kill -TERM "$SING_PID" 2>/dev/null || true
WAIT_COUNT=0
while kill -0 "$SING_PID" 2>/dev/null && (( WAIT_COUNT < 50 )); do
  sleep 0.1
  WAIT_COUNT=$((WAIT_COUNT + 1))
done
if kill -0 "$SING_PID" 2>/dev/null; then
  echo "error: sing-box did not stop cleanly on SIGTERM" >&2
  exit 1
fi
wait "$SING_PID" 2>/dev/null || true
SING_PID=""

WAIT_COUNT=0
while (( WAIT_COUNT < 50 )); do
  if ! list_utuns | grep -Fxq "$NEW_UTUN"; then
    break
  fi
  sleep 0.1
  WAIT_COUNT=$((WAIT_COUNT + 1))
done
if list_utuns | grep -Fxq "$NEW_UTUN"; then
  echo "error: $NEW_UTUN is still present after sing-box stopped" >&2
  exit 1
fi

echo "==> PASS: utun + auto_route + process_path verified on macOS $DARWIN_RELEASE"
