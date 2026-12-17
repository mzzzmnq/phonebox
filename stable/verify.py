"""Regression test against an isolated publish, never a running personal Agent."""
import http.client
import json
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

def verify(exe):
    with tempfile.TemporaryDirectory() as tmp:
        config = Path(tmp) / "test.json"
        config.write_text(json.dumps({
            "deviceSerial": "test-DO-NOT-ATTACH", "lan": {"enabled": False},
            "updates": {"auto": True}, "pages": [{"id": "home", "title": "Home",
            "widgets": [{"id": "clock", "type": "clock", "x": 0, "y": 0, "w": 6, "h": 4}]}]
        }), encoding="utf-8")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]

        def api(route, method="GET", status=200, headers=None):
            client = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
            try:
                client.request(method, "/api/" + route, headers=headers or {})
                r = client.getresponse()
                if r.status != status:
                    raise RuntimeError((route, r.status, status))
                if status != 200:
                    return
                if route == "stream":
                    for _ in range(50):
                        line = r.readline()
                        if line.startswith(b"data:"):
                            data = json.loads(line[5:])
                            if isinstance(data, dict) and "pc" in data:
                                return data
                    raise RuntimeError("No live state")
                return json.load(r)
            finally:
                client.close()

        proc = subprocess.Popen([str(exe), "--config", str(config), "--port", str(port)], cwd=exe.parent)
        try:
            deadline = time.monotonic() + 30
            while True:
                if proc.poll() is not None:
                    raise RuntimeError("Agent quit before startup")
                try:
                    info = api("info")
                    break
                except ConnectionError:
                    if time.monotonic() > deadline:
                        raise
                    time.sleep(0.5)
            if Path(info["configPath"]) != config or not api("update").get("pinned"):
                raise RuntimeError("Expected an isolated fixed build")
            if api("settings")["updates"]["auto"] is not False:
                raise RuntimeError("Legacy setting enabled updates")
            for route in ["phone/install", "update/check", "update/apply"]:
                api(route, "POST", 403)
            api("update/changelog", status=403)
            api("app/apk", status=404, headers={"X-PhoneBox-App": "0.9.0"})
            # Upstream performs its first check 20 seconds after starting.
            time.sleep(24)
            report = api("update")
            state = report["status"]
            if report["auto"] or any(state[k] for k in ("lastCheck","latest","appUpdate","agentUpdate","error")):
                raise RuntimeError("Unexpected release activity")
            for route in ("state", "stream"):
                sample = api(route)
                if sample["update"] is not None or "pc" not in sample:
                    raise RuntimeError("Unexpected " + route + " payload")
            print("PASS: legacy config, disabled endpoints, delayed status, polling and SSE")
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=10)

if __name__ == "__main__":
    verify(Path(sys.argv[1]).resolve(strict=True))
