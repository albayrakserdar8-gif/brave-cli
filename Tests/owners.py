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
    c = new(first)
    run(first, a, "group", b, ok=False)
    run(first, a, "group", c)
    run(first, a, "ungroup", c)
    steps = [[a, "fill", "--sel", "[name=name]", "İstanbul"], [a, "js", "return document.forms.f.name.value"]]
    assert run(first, "batch", data=json.dumps(steps))["results"][1]["text"] == "İstanbul"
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
