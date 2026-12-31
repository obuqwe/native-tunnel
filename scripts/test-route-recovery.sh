#!/bin/bash
# Run after swift build. No installed daemon, system network calls or TUN.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bin=".build/debug"
grep -v '/NativeVPNDaemon.build/' "$bin/nativevpnd.product/Objects.LinkFileList" > "$work/objects"
swiftc -swift-version 6 -I "$bin/Modules" -I .build/checkouts/Yams/Sources/CYaml/include \
    -Xlinker -filelist -Xlinker "$work/objects" Sources/NativeVPNDaemon/{ProcessSupervisor,DaemonSupport,MemoryMetrics}.swift \
    Tests/RouteRecovery/main.swift -o "$work/check"

# Only emulate the child processes and the supervisor's readiness probe.
cat > "$work/engine" <<'PY'
#!/usr/bin/env python3
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import sys

if sys.argv[1] != "run":
    sys.exit(0)
with open(sys.argv[3]) as file:
    controller = json.load(file)["experimental"]["clash_api"]["external_controller"]

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"downloadTotal":0,"uploadTotal":0}')

HTTPServer(("127.0.0.1", int(controller.split(":")[-1])), Handler).serve_forever()
PY
chmod 700 "$work/engine"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
"$work/check" "$work" "$port"
