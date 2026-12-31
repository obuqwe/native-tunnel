"""Run after swift build. Only copied peers and a temporary, in-memory test profile."""
import contextlib
import json
import os
import plistlib
from pathlib import Path
import shutil
import subprocess
import tempfile

BIN = Path(".build/debug")
PLAN = {"executable": "/bin/sh", "domainSuffixes": ["example.test"]}


class Client:
    def __init__(self, path):
        self.p = subprocess.Popen([path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.n = 0
        assert "serverInfo" in self.rpc("initialize", protocolVersion="2025-11-25")["result"]
        self.p.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        tools = self.rpc("tools/list")["result"]["tools"]
        assert len(tools) == 5 and all(not t["inputSchema"]["additionalProperties"] for t in tools)

    def rpc(self, method, **params):
        self.n += 1
        self.p.stdin.write(json.dumps(dict(jsonrpc="2.0", method=method, id=self.n, params=params)) + "\n")
        self.p.stdin.flush()
        raw = self.p.stdout.readline()
        assert all(x not in raw for x in ["sensitive", "foreign.test", "/private/other", "secret-id", "private-"]), raw
        msg = json.loads(raw)
        assert msg["id"] == self.n
        return msg

    def call(self, name, **args):
        msg = self.rpc("tools/call", name=name, arguments=args)
        assert "result" in msg, msg
        result = msg["result"]
        data = result["structuredContent"]
        assert data == json.loads(result["content"][0]["text"])
        assert result["isError"] == (data["status"] == "error")
        return data

    def close(self):
        if self.p.poll() is None:
            self.p.stdin.close()
            self.p.wait(timeout=4)


@contextlib.contextmanager
def pair(directory, scenario, *extra):
    app = subprocess.Popen([directory / "NativeVPNApp", "--agent-fixture", scenario, directory.parents[2], *extra],
                           stdout=subprocess.PIPE, text=True)
    try:
        assert app.stdout.readline().strip() == "ready"
        with contextlib.closing(Client(directory / "nativevpn-mcp")) as client:
            yield client
        print("PASS", scenario, flush=True)
    finally:
        app.terminate()
        app.wait(timeout=4)


def exercise(d):
    with contextlib.closing(Client(d / "nativevpn-mcp")) as client:
        assert client.call("route_inspect", pid=os.getpid())["code"] == "gui_unavailable"
    for scenario, expected in [("disabled", "integration_disabled"), ("proxy", "system_proxy_unsupported"),
                               ("existing", "already_direct"), ("conflict", "conflict")]:
        with pair(d, scenario) as c:
            r = c.call("bypass_plan", **PLAN)
            assert r.get("code", r["status"]) == expected and "planId" not in r and "leaseId" not in r, r
    for scenario, expected in [("deny", "approval_denied"), ("failed", "reload_failed"), ("stale", "stale_plan")]:
        with pair(d, scenario) as c:
            plan = c.call("bypass_plan", **PLAN)
            assert c.call("bypass_apply", planId=plan["planId"])["code"] == expected
    for scenario in ["lost_reply", "edit_during_reload", "different_lease"]:
        with pair(d, scenario) as c:
            plan = c.call("bypass_plan", **PLAN)
            failure = c.call("bypass_apply", planId=plan["planId"])
            assert failure["code"] == "state_unconfirmed", failure
            after = c.call("bypass_plan", **PLAN)
            assert after["status"] == ("already_direct" if scenario == "different_lease" else "planned"), after
    with pair(d, "replay") as c:
        executable = d.parents[2] / "replay"
        shutil.copy("/bin/sh", executable)
        args = dict(PLAN, executable=str(executable))
        plan = c.call("bypass_plan", **args)
        assert c.call("bypass_apply", planId=plan["planId"])["status"] == "applied_unverified"
        executable.rename(d.parents[2] / "replaced")
        shutil.copy("/bin/sh", executable)
        assert c.call("bypass_apply", planId=plan["planId"])["code"] == "file_changed"
        assert c.call("bypass_plan", **args)["status"] == "planned"
    with pair(d, "no_snapshot") as c:
        domains = ["example.test", "other.test"]
        plan = c.call("bypass_plan", executable="/bin/sh", domainSuffixes=domains)
        key = c.call("bypass_apply", planId=plan["planId"])["leaseId"]
        rows = c.call("route_verify", leaseId=key)["results"]
        assert rows == [dict(domain=d, status="unknown", reason="observation_unavailable") for d in domains], rows
    with pair(d, "identity") as c:
        for path in ["/private/tmp", "/bin/sh*", "sh"]:
            assert c.call("bypass_plan", executable=path, domainSuffixes=["example.test"])["status"] == "error"
        for args in [dict(PLAN, confirmed=True), dict(PLAN, ttlSeconds=True), dict(PLAN, domainSuffixes=[])]:
            assert c.rpc("tools/call", name="bypass_plan", arguments=args)["error"]["code"] == -32602
        path = d.parents[2] / "probe"
        shutil.copy("/bin/sh", path)
        plan = c.call("bypass_plan", **dict(PLAN, executable=str(path)))
        path.rename(d.parents[2] / "previous")
        shutil.copy("/bin/sh", path)
        assert c.call("bypass_apply", planId=plan["planId"])["code"] == "file_changed"
        p = subprocess.Popen(["/bin/sleep", "15"])
        try:
            result = c.call("route_inspect", pid=p.pid, domain="example.test")
            plan = c.call("bypass_plan", executable=result["executable"], pid=p.pid, domainSuffixes=["example.test"])
        finally:
            p.terminate()
            p.wait()
        assert c.call("bypass_apply", planId=plan["planId"])["code"] == "stale_pid"
    for scenario in ["disabled_rule", "ambiguous", "rollback_failed", "reset", "clear_grant"]:
        with pair(d, scenario) as c:
            plan = c.call("bypass_plan", **PLAN)
            assert plan["status"] == "planned" and plan["ttlSeconds"] == 900, plan
            applied = c.call("bypass_apply", planId=plan["planId"])
            assert applied["status"] == "applied_unverified", applied
            assert c.call("bypass_apply", planId=plan["planId"]) == applied
            key = applied["leaseId"]
            with contextlib.closing(Client(d / "nativevpn-mcp")) as other:
                assert other.call("bypass_revert", leaseId=key)["code"] == "not_owner"
            r = c.call("route_verify", leaseId=key, windowSeconds=1)
            if scenario == "reset":
                assert r["observedRoute"] == "direct" and "https" not in r
            else:
                assert r["status"] == "unknown" and "observedRoute" not in r, r
            if scenario == "rollback_failed":
                assert c.call("bypass_revert", leaseId=key)["code"] == "state_unconfirmed"
            else:
                assert c.call("bypass_revert", leaseId=key)["status"] == "reverted"
                assert c.call("bypass_revert", leaseId=key)["status"] == "already_expired"
    with pair(d, "grant") as c:
        for ttl in [900, 600]:
            plan = c.call("bypass_plan", **PLAN, ttlSeconds=ttl)
            assert plan["requiresApproval"] == (ttl == 900)
            key = c.call("bypass_apply", planId=plan["planId"])["leaseId"]
            assert c.call("bypass_revert", leaseId=key)["status"] == "reverted"
        for args in [dict(PLAN, ttlSeconds=901), dict(PLAN, domainSuffixes=["other.test"])]:
            plan = c.call("bypass_plan", **args)
            assert plan["requiresApproval"]
            assert c.call("bypass_apply", planId=plan["planId"])["code"] == "approval_denied"
    with pair(d, "chains") as c:
        domains = ["block.test", "example.test", "mixed.test", "vpn.test"]
        plan = c.call("bypass_plan", executable="/bin/sh", domainSuffixes=domains)
        lease = c.call("bypass_apply", planId=plan["planId"])["leaseId"]
        evidence = c.call("route_verify", leaseId=lease, windowSeconds=1)
        assert [x["status"] for x in evidence["results"]] == ["blocked", "unknown", "mixed", "vpn"], evidence
    with pair(d, "agent_exit") as c:
        plan = c.call("bypass_plan", **PLAN)
        c.call("bypass_apply", planId=plan["planId"])
        c.close()
        with contextlib.closing(Client(d / "nativevpn-mcp")) as other:
            existing = other.call("bypass_plan", **PLAN)
            assert existing["status"] == "already_direct" and "leaseId" not in existing
            assert existing["expectedRoutes"] == ["direct"], existing


def loopback(d):
    import concurrent.futures
    import http.client
    import select
    import socket
    import struct
    import time

    def listener():
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        s.listen(5)
        return s

    def port(s):
        return s.getsockname()[1]

    with listener() as a, listener() as b:
        inbound, api = port(a), port(b)
    with listener() as direct, listener() as fallback, pair(d, "loopback", str(api)) as client, concurrent.futures.ThreadPoolExecutor(1) as pool:
        plan = client.call("bypass_plan", executable="/usr/bin/curl", domainSuffixes=["example.test"])
        lease = client.call("bypass_apply", planId=plan["planId"])["leaseId"]

        def probe(name, host, expected, other=False):
            source = json.loads((d.parents[2] / (name + ".json")).read_text())
            config = {
                "dns": {"servers": [{"type": "hosts", "tag": "local", "predefined": {
                    "example.test": "127.0.0.1", "other.test": "127.0.0.1"}}]},
                "inbounds": [{"type": "mixed", "listen": "127.0.0.1", "listen_port": inbound}],
                "outbounds": [{"type": "direct", "tag": "direct", "domain_resolver": "local"},
                              {"type": "http", "tag": "fallback", "server": "127.0.0.1", "server_port": port(fallback)}],
                "route": {"rules": source["route"]["rules"], "final": "fallback", "find_process": True},
                "experimental": {"clash_api": {"external_controller": f"127.0.0.1:{api}"}}
            }
            path = d.parents[2] / "test.json"
            path.write_text(json.dumps(config))
            engine = subprocess.Popen(["build/sing-box", "run", "-c", path, "--disable-color"], stderr=subprocess.PIPE)
            try:
                for _ in range(50):
                    if engine.poll() is not None:
                        raise AssertionError(engine.stderr.read().decode())
                    try:
                        with socket.create_connection(("127.0.0.1", inbound), timeout=0.1):
                            break
                    except OSError:
                        time.sleep(0.05)
                if expected == "direct":
                    verify = pool.submit(client.call, "route_verify", leaseId=lease, windowSeconds=2)
                    time.sleep(0.55)
                if other:
                    proc = subprocess.Popen(["/usr/bin/nc", "-X", "connect", "-x", f"127.0.0.1:{inbound}",
                                             host, str(port(direct))], stdin=subprocess.PIPE, stderr=subprocess.PIPE)
                else:
                    proc = subprocess.Popen(["/usr/bin/curl", "-q", "--noproxy", "", "-sS", "--max-time", "6",
                                             "-x", f"http://127.0.0.1:{inbound}", f"https://{host}:{port(direct)}"],
                                            stderr=subprocess.PIPE)
                try:
                    ready = select.select([direct, fallback], [], [], 4)[0]
                    assert ready, "No loopback connection"
                    actual = "direct" if ready[0] == direct else "fallback"
                    with ready[0].accept()[0] as peer:
                        peer.settimeout(3)
                        if actual == "fallback":
                            peer.recv(4096)
                            peer.sendall(b"HTTP/1.1 200 OK\r\n\r\n")
                        time.sleep(0.25)
                        conn = http.client.HTTPConnection("127.0.0.1", api, timeout=1)
                        conn.request("GET", "/connections")
                        response = json.loads(conn.getresponse().read())
                        conn.close()
                        rows = response.get("connections") or []
                        print(name, "nc" if other else "curl", host, actual,
                              [r["chains"] for r in rows], flush=True)
                        assert expected == actual
                        if actual == "direct":
                            evidence = verify.result(timeout=4)
                            assert evidence.get("observedRoute") == "direct", evidence
                            print("MCP route_verify", evidence["observedRoute"])
                            peer.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                    if actual == "direct":
                        err = proc.communicate(timeout=4)[1].decode()
                        assert proc.returncode != 0
                        print("HTTPS application result:", err.strip())
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                    proc.wait()
            finally:
                engine.terminate()
                engine.wait(timeout=5)

        probe("active", "example.test", "direct")
        probe("active", "other.test", "fallback")
        probe("active", "example.test", "fallback", other=True)
        assert client.call("bypass_revert", leaseId=lease)["status"] == "reverted"
        probe("base", "example.test", "fallback")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        bundle = Path(tmp).resolve() / "Fixture.app"
        directory = bundle / "Contents" / "MacOS"
        directory.mkdir(parents=True)
        (bundle / "Contents" / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.nativevpn.test-peer", "CFBundleExecutable": "NativeVPNApp",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "1"
        }))
        shutil.copy(BIN / "VPNCoreTestRunner", directory / "NativeVPNApp")
        shutil.copy(BIN / "nativevpn-mcp", directory / "nativevpn-mcp")
        for target in [directory / "nativevpn-mcp", bundle]:
            subprocess.run(["codesign", "--force", "--sign", "-", target], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
        import sys
        if "--loopback" in sys.argv:
            loopback(directory)
        else:
            exercise(directory)
