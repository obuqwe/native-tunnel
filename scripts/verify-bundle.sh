#!/bin/bash
set -euo pipefail

app="${1:?Expected path to Native.app}"
target="${2:?Expected arm64 or x86_64}"
case "$target" in arm64|x86_64) ;; *) exit 2 ;; esac

/usr/bin/codesign --verify --deep --strict "$app"
for component in MacOS/NativeVPNApp MacOS/nativevpn-mcp Resources/nativevpnd Resources/sing-box; do
    binary="$app/Contents/$component"
    if [[ ! -x "$binary" ]] || ! /usr/bin/lipo "$binary" -verify_arch "$target"; then
        echo "Missing $target executable: $component" >&2
        exit 1
    fi
done

# Never trigger Rosetta to smoke-test a cross-compiled bundle.
host="$(uname -m)"
if [[ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then
    host="arm64"
fi
if [[ "$target" != "$host" ]]; then
    echo "Verified $target bundle statically on $host"
    exit 0
fi
reply="$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | "$app/Contents/MacOS/nativevpn-mcp")"
for tool in route_inspect bypass_plan bypass_apply route_verify bypass_revert; do
    grep -Fq "\"$tool\"" <<< "$reply"
done
echo "Verified $target bundle and five MCP tools"
