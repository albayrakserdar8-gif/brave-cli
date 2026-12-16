"""Daemon fixture for a tab that closes between extraction and Next lookup."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory(dir="/tmp") as home, socket.socket(socket.AF_UNIX) as server:
    server.bind(home + "/sock")
    server.listen()
    server.settimeout(5)
    dest = Path(home) / "rows.json"
    dest.write_text("old data")
    env = dict(os.environ, SAFARI_CLI_HOME=home)
    with subprocess.Popen([sys.argv[1], "t20", "crawl", "--json", "-o", str(dest)],
                          env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
        try:
            for tool, reply in [
                ("table", dict(ok=True, text='[{"price":"20"}]')),
                ("js", dict(ok=False, kind="gone", text="Tab t20 is gone")),
            ]:
                conn, _ = server.accept()
                with conn, conn.makefile("rb") as stream:
                    conn.settimeout(5)
                    assert json.loads(stream.readline())["tool"] == tool
                    conn.sendall((json.dumps(reply) + "\n").encode())
            out, err = proc.communicate(timeout=5)
        finally:
            if proc.poll() is None:
                proc.kill()
    result = json.loads(out)
    assert proc.returncode == 1 and not err and not result["ok"], result
    assert result["kind"] == "gone" and "Tab t20 is gone" in result["error"], result
    assert result["pages"] == 1 and result["rows"] == [{"price": "20"}], result
    assert dest.read_text() == "old data" and "file" not in result, result
