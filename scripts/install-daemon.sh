#!/bin/bash
set -euo pipefail
umask 022

LABEL="com.nativevpn.daemon"
SUPPORT_DIR="/Library/Application Support/NativeVPN"
BIN_DIR="$SUPPORT_DIR/bin"
RUN_DIR="$SUPPORT_DIR/run"
RULESETS_DIR="$SUPPORT_DIR/rulesets"
SOCKET_DIR="/var/run/nativevpn"
PLIST_PATH="/Library/LaunchDaemons/$LABEL.plist"

fail() {
    printf 'install-daemon: error: %s\n' "$*" >&2
    exit 1
}

note() {
    printf 'install-daemon: %s\n' "$*"
}

if [[ "$(id -u)" -ne 0 ]]; then
    fail "must be run as root (use sudo or invoke installation from the app)"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
PARENT_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
PROJECT_ROOT="$PARENT_DIR"

resolve_binary() {
    local directory="$1"
    local name="$2"
    if [[ -f "$directory/$name" && ! -d "$directory/$name" ]]; then
        printf '%s\n' "$directory/$name"
        return 0
    fi
    if [[ -f "$directory/bin/$name" && ! -d "$directory/bin/$name" ]]; then
        printf '%s\n' "$directory/bin/$name"
        return 0
    fi
    return 1
}

resource_has_binaries() {
    local directory="$1"
    [[ -n "$directory" && -d "$directory" ]] || return 1
    [[ -f "$directory/nativevpnd" || -f "$directory/bin/nativevpnd" ]] || return 1
    [[ -f "$directory/sing-box" || -f "$directory/bin/sing-box" ]] || return 1
}

find_resource_dir() {
    local explicit="${1:-}"
    local candidate

    if [[ -n "$explicit" ]]; then
        candidate="$explicit"
        if [[ -d "$candidate/Contents/Resources" ]]; then
            candidate="$candidate/Contents/Resources"
        fi
        if resource_has_binaries "$candidate"; then
            (cd "$candidate" && pwd -P)
            return 0
        fi
        return 1
    fi

    for candidate in \
        "$SCRIPT_DIR" \
        "$PARENT_DIR" \
        "$PARENT_DIR/Resources" \
        "$PROJECT_ROOT/dist/NativeVPN.app/Contents/Resources" \
        "$PROJECT_ROOT/build/NativeVPN.app/Contents/Resources" \
        "$PROJECT_ROOT/.app/Contents/Resources" \
        "$PROJECT_ROOT/build" \
        "$PROJECT_ROOT/.build/release" \
        "$PROJECT_ROOT/.build/arm64-apple-macosx/release"
    do
        if resource_has_binaries "$candidate"; then
            (cd "$candidate" && pwd -P)
            return 0
        fi
    done

    for candidate in \
        "$PROJECT_ROOT"/dist/*.app/Contents/Resources \
        "$PROJECT_ROOT"/build/*.app/Contents/Resources \
        "$PROJECT_ROOT"/*.app/Contents/Resources
    do
        [[ -d "$candidate" ]] || continue
        if resource_has_binaries "$candidate"; then
            (cd "$candidate" && pwd -P)
            return 0
        fi
    done

    return 1
}

find_binary_in_dirs() {
    local name="$1"
    shift
    local directory
    for directory in "$@"; do
        [[ -n "$directory" && -d "$directory" ]] || continue
        if resolve_binary "$directory" "$name"; then
            return 0
        fi
    done
    return 1
}

SEARCH_DIRS=(
    "$SCRIPT_DIR"
    "$PARENT_DIR"
    "$PARENT_DIR/Resources"
    "$PROJECT_ROOT/dist/NativeVPN.app/Contents/Resources"
    "$PROJECT_ROOT/build/NativeVPN.app/Contents/Resources"
    "$PROJECT_ROOT/.app/Contents/Resources"
    "$PROJECT_ROOT/build"
    "$PROJECT_ROOT/.build/release"
    "$PROJECT_ROOT/.build/arm64-apple-macosx/release"
    "$PROJECT_ROOT"/dist/*.app/Contents/Resources
    "$PROJECT_ROOT"/build/*.app/Contents/Resources
    "$PROJECT_ROOT"/*.app/Contents/Resources
)

if [[ -n "${1:-}" ]]; then
    if ! RESOURCE_DIR="$(find_resource_dir "$1")"; then
        fail "resource directory '$1' does not contain nativevpnd and sing-box"
    fi
    if ! NATIVEVPND_SRC="$(resolve_binary "$RESOURCE_DIR" nativevpnd)"; then
        fail "nativevpnd executable not found in $RESOURCE_DIR"
    fi
    if ! SING_BOX_SRC="$(resolve_binary "$RESOURCE_DIR" sing-box)"; then
        fail "sing-box executable not found in $RESOURCE_DIR"
    fi
else
    if RESOURCE_DIR="$(find_resource_dir)"; then
        if ! NATIVEVPND_SRC="$(resolve_binary "$RESOURCE_DIR" nativevpnd)"; then
            fail "nativevpnd executable not found in $RESOURCE_DIR"
        fi
        if ! SING_BOX_SRC="$(resolve_binary "$RESOURCE_DIR" sing-box)"; then
            fail "sing-box executable not found in $RESOURCE_DIR"
        fi
    else
        if ! NATIVEVPND_SRC="$(find_binary_in_dirs nativevpnd "${SEARCH_DIRS[@]}")"; then
            fail "nativevpnd executable not found; pass .app/Contents/Resources as the first argument"
        fi
        if ! SING_BOX_SRC="$(find_binary_in_dirs sing-box "${SEARCH_DIRS[@]}")"; then
            fail "sing-box executable not found; pass .app/Contents/Resources as the first argument"
        fi
        RESOURCE_DIR="standard build locations"
    fi
fi

if [[ -n "${2:-}" ]]; then
    ALLOWED_UID="$2"
else
    ALLOWED_UID="$(stat -f%u /dev/console 2>/dev/null || true)"
    if [[ -z "$ALLOWED_UID" ]]; then
        ALLOWED_UID="${SUDO_UID:-0}"
    fi
fi

if [[ ! "$ALLOWED_UID" =~ ^[0-9]+$ ]]; then
    fail "ALLOWED_UID must be a numeric UID (got '$ALLOWED_UID')"
fi

note "using resources from $RESOURCE_DIR"
note "allowing console UID $ALLOWED_UID (root is always allowed)"

install -d -o root -g wheel -m 0755 \
    "$SUPPORT_DIR" \
    "$BIN_DIR" \
    "$RULESETS_DIR" \
    "$SOCKET_DIR"
install -d -o root -g wheel -m 0700 "$RUN_DIR"

chown root:wheel \
    "$SUPPORT_DIR" \
    "$BIN_DIR" \
    "$RUN_DIR" \
    "$RULESETS_DIR" \
    "$SOCKET_DIR"
chmod 0755 \
    "$SUPPORT_DIR" \
    "$BIN_DIR" \
    "$RULESETS_DIR" \
    "$SOCKET_DIR"
chmod 0700 "$RUN_DIR"

if /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
    note "unloading existing $LABEL service"
    /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        if ! /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
            break
        fi
        /bin/sleep 0.2
    done
fi

TEMP_DAEMON="$BIN_DIR/.nativevpnd.new.$$"
TEMP_CORE="$BIN_DIR/.sing-box.new.$$"
TEMP_PLIST="$PLIST_PATH.tmp.$$"
cleanup_temps() {
    /bin/rm -f "$TEMP_DAEMON" "$TEMP_CORE" "$TEMP_PLIST"
}
trap cleanup_temps EXIT

install -o root -g wheel -m 0755 "$NATIVEVPND_SRC" "$TEMP_DAEMON"
install -o root -g wheel -m 0755 "$SING_BOX_SRC" "$TEMP_CORE"

/usr/bin/codesign --force --sign - "$TEMP_DAEMON"
/usr/bin/codesign --force --sign - "$TEMP_CORE"

chown root:wheel "$TEMP_DAEMON" "$TEMP_CORE"
chmod 0755 "$TEMP_DAEMON" "$TEMP_CORE"

/bin/mv -f "$TEMP_DAEMON" "$BIN_DIR/nativevpnd"
/bin/mv -f "$TEMP_CORE" "$BIN_DIR/sing-box"

cat > "$TEMP_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN_DIR/nativevpnd</string>
        <string>--allowed-uid</string>
        <string>$ALLOWED_UID</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>5</integer>
</dict>
</plist>
EOF

chown root:wheel "$TEMP_PLIST"
chmod 0644 "$TEMP_PLIST"
/usr/bin/plutil -lint "$TEMP_PLIST" >/dev/null
/bin/mv -f "$TEMP_PLIST" "$PLIST_PATH"

/bin/launchctl enable "system/$LABEL" >/dev/null 2>&1 || true

set +e
BOOTSTRAP_OUTPUT="$(/bin/launchctl bootstrap system "$PLIST_PATH" 2>&1)"
BOOTSTRAP_STATUS=$?
set -e

if [[ "$BOOTSTRAP_STATUS" -ne 0 ]]; then
    printf 'install-daemon: launchctl bootstrap failed (exit %s)\n' \
        "$BOOTSTRAP_STATUS" >&2
    if [[ -n "$BOOTSTRAP_OUTPUT" ]]; then
        printf '%s\n' "$BOOTSTRAP_OUTPUT" >&2
    fi
    if [[ "$BOOTSTRAP_STATUS" -eq 5 ]] \
        || [[ "$BOOTSTRAP_OUTPUT" == *"Input/output error"* ]] \
        || [[ "$BOOTSTRAP_OUTPUT" == *": 5:"* ]]; then
        cat >&2 <<'EOF'
install-daemon: error code 5 (EIO) usually means macOS blocked the background
daemon in Login Items. Open System Settings > General > Login Items & Extensions,
allow/approve NativeVPN (or remove a stale blocked entry), then rerun this script.
EOF
    fi
    exit "$BOOTSTRAP_STATUS"
fi

if ! /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
    fail "bootstrap succeeded but $LABEL is not registered with launchd"
fi

note "installed $LABEL"
printf '  socket: %s\n  plist:  %s\n  uid:    %s\n' \
    "$SOCKET_DIR/control.sock" "$PLIST_PATH" "$ALLOWED_UID"
