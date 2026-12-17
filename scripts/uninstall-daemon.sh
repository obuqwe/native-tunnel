#!/bin/bash
set -euo pipefail

LABEL="com.nativevpn.daemon"
SUPPORT_DIR="/Library/Application Support/NativeVPN"
SOCKET_DIR="/var/run/nativevpn"
PLIST_PATH="/Library/LaunchDaemons/$LABEL.plist"

fail() {
    printf 'uninstall-daemon: error: %s\n' "$*" >&2
    exit 1
}

if [[ "$(id -u)" -ne 0 ]]; then
    fail "must be run as root (use sudo)"
fi

if /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
    /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
        if ! /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
            break
        fi
        /bin/sleep 0.2
    done
fi

# Also handle a plist that is loaded but does not match the service label query.
/bin/launchctl bootout system "$PLIST_PATH" >/dev/null 2>&1 || true

# Flush any active Kill Switch anchor before removing daemon resources.
/sbin/pfctl -a "com.apple/nativevpn.killswitch" -F all >/dev/null 2>&1 || true

/bin/rm -f "$PLIST_PATH"
/bin/rm -rf "$SOCKET_DIR"
/bin/rm -rf "$SUPPORT_DIR"

/usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
/usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true

printf 'NativeVPN daemon uninstalled (%s removed).\n' "$LABEL"
