"""Live checks against local fixtures. Never close tabs outside the test's own IDs."""
import json
import os
import subprocess
import sys

binary, url = sys.argv[1:]
first, other = (f"test{os.getpid()}{n}" for n in (1, 2))
tabs = {}

def run(owner, *args, ok=True, data=None):
    p = subprocess.run([binary, *args, "--json"], env=dict(os.environ, BRAVE_OWNER=owner),
                       input=data, capture_output=True, text=True, timeout=40)
    reply = json.loads(p.stdout)
    assert reply["ok"] == ok and (p.returncode == 0) == ok, (args, reply)
    return reply

def new(owner):
    tab = run(owner, "open", url + "/fixture.html")["tab"]
    tabs[tab] = owner
    return tab

try:
    a, b = new(first), new(other)
    assert run(first, "read")["tab"] == a
    assert run(other, "read")["tab"] == b
    assert b not in run(first, "tabs")["text"].split()
    assert run(first, b, "read", ok=False)["kind"] == "owner"
    assert run("", b, "close", ok=False)["kind"] == "owner"
    if "input: trusted" in run(first, "status")["text"]:
        assert 'textbox "Name"' in run(first, a, "ax", "-q", "Name")["text"]
        assert "Nodes" in json.loads(run(first, a, "metrics")["text"])
        samples = run(first, a, "metrics", "--samples", "2", "--interval", "100")["samples"]
        assert len(samples) == 2 and all("Nodes" in s for s in samples)
    c = new(first)
    run(first, a, "group", b, ok=False)
    run(first, a, "group", c)
    run(first, a, "ungroup", c)
    steps = [[a, "fill", "--sel", "[name=name]", "İstanbul"], [a, "js", "return document.forms.f.name.value"]]
    assert run(first, "batch", data=json.dumps(steps))["results"][1]["text"] == "İstanbul"
    # The agent must not edit a previous selection when a date field follows it.
    run(first, a, "js", """const d = document.createElement('input'); d.type='date';
        d.id='day'; d.setAttribute('aria-label','Due date'); document.body.prepend(d); return true""")
    tree = run(first, a, "read", "--full")["text"]
    def ref(label):
        return next(line.split()[0] for line in tree.splitlines() if f'"{label}"' in line and line.startswith("e"))
    run(first, a, "fill", ref("Name")+"=Ada", ref("Note")+"=Test", ref("Due date")+"=2026-12-17", "--background")
    verify = [a, "js", "return [document.forms.f.name.value,document.querySelector('#note').innerText,document.querySelector('#day').value].join('|')"]
    assert run(first, *verify)["text"] == "Ada|Test|2026-12-17"
    messages = [
        {"id": 1, "method": "initialize", "params": {"protocolVersion":"2025-11-25"}},
        {"method":"notifications/initialized"},
        {"id": 2, "method": "tools/list"},
        {"id": 3, "method": "tools/call", "params": {"name":"brave", "arguments":{"steps":[[b,"read"]]}}},
        {"id": 4, "method": "tools/call", "params": {"name":"brave", "arguments":{"steps":[verify]}}},
    ]
    proc = subprocess.run([binary, "mcp"], env=dict(os.environ, BRAVE_OWNER=first),
                          input="".join(json.dumps(dict(m, jsonrpc="2.0"))+"\n" for m in messages),
                          capture_output=True, text=True, timeout=40, check=True)
    replies = [json.loads(line) for line in proc.stdout.splitlines()]
    assert [r["id"] for r in replies] == [1, 2, 3, 4]
    assert replies[2]["result"]["isError"]
    result = json.loads(replies[3]["result"]["content"][0]["text"])
    assert result[0]["text"] == "Ada|Test|2026-12-17"
    run(first, a, "handoff")
    tabs[a] = ""
    run(first, a, "read", ok=False)
    assert run("", a, "read")["tab"] == a
    run(first, "close", "--agents")
    assert run(other, b, "read")["tab"] == b
    assert run("", a, "read")["tab"] == a
finally:
    for tab, owner in tabs.items():
        subprocess.run([binary, tab, "close"], env=dict(os.environ, BRAVE_OWNER=owner),
                       capture_output=True, timeout=20)
