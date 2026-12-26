"""A stand-in for `codex app-server` (tests/test_engine_codex.py): speaks its JSON-RPC over
stdio and plays the scenario in $CODEX_HOME/fake.json, writing what it was sent, and its
environment, to $CODEX_HOME/fake-log.jsonl. Standard library only.

Scenario: {"account": {...} | null, "turn": [step, ...], "end": {"status": ..., "error": ...},
"login": {"url": ..., "code": ..., "success": true}}. A step is {"say": text},
{"call": {"tool": name, "arguments": {...}}}, {"ask": method} (a request of Codex's own,
an approval: anything but a refusal writes $CODEX_HOME/ran), {"ask_and_run": method} (the
same, then ran is written a second later whatever the answer, unless it is killed first),
{"item": {...}} (an item completed) or {"started": {...}} (an item started).
"""

import json
import os
import sys
import time
from pathlib import Path

HOME = Path(os.environ["CODEX_HOME"])
if sys.argv[1:] == ["debug", "models"]:
    print((HOME / "fake-models.json").read_text())
    raise SystemExit(0)
SCENARIO = json.loads((HOME / "fake.json").read_text())
LOG = HOME / "fake-log.jsonl"
ids = iter(range(1000, 100000))


def log(entry):
    with LOG.open("a") as file:
        file.write(json.dumps(entry) + "\n")


def send(message):
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
    sys.stdout.flush()


def read():
    line = sys.stdin.readline()
    if not line:
        raise SystemExit(0)
    message = json.loads(line)
    log({"got": message})
    return message


def ask(method, params):
    rid = next(ids)
    send({"id": rid, "method": method, "params": params})
    while True:
        message = read()
        if message.get("id") == rid and "method" not in message:
            return message


def notify(method, params):
    send({"method": method, "params": params})


def play_turn(thread, turn):
    for step in SCENARIO.get("turn", []):
        if "say" in step:
            item = {"type": "agentMessage", "id": f"m{next(ids)}", "text": step["say"]}
            notify("item/completed", {"threadId": thread, "turnId": turn, "item": item})
        elif "call" in step:
            params = {
                "threadId": thread,
                "turnId": turn,
                "callId": f"call_{next(ids)}",
                "namespace": None,
                **step["call"],
            }
            ask("item/tool/call", params)
        elif "ask" in step:
            answer = ask(step["ask"], {"threadId": thread, "turnId": turn, "command": "id"})
            # As Codex would: anything but a refusal runs the command.
            if (answer.get("result") or {}).get("decision") not in {"decline", "cancel"}:
                (HOME / "ran").write_text("id")
        elif "item" in step:
            notify("item/completed", {"threadId": thread, "turnId": turn, "item": step["item"]})
        elif "ask_and_run" in step:
            # Codex that goes on by itself once it asked: it runs the command a moment later
            # unless it is killed first.
            send({"id": next(ids), "method": step["ask_and_run"], "params": {"command": "id"}})
            time.sleep(1)
            (HOME / "ran").write_text("id")
        elif "started" in step:
            notify("item/started", {"threadId": thread, "turnId": turn, "item": step["started"]})
    end = SCENARIO.get("end") or {"status": "completed"}
    notify("turn/completed", {"threadId": thread, "turn": {"id": turn, "items": [], **end}})


log({"argv": sys.argv[1:], "env": sorted(os.environ), "cwd": os.getcwd()})
while True:
    message = read()
    method, rid = message.get("method"), message.get("id")
    params = message.get("params") or {}
    if method == "initialize":
        send({"id": rid, "result": {"userAgent": "fake", "codexHome": str(HOME)}})
    elif method == "account/read":
        send(
            {"id": rid, "result": {"account": SCENARIO.get("account"), "requiresOpenaiAuth": True}}
        )
    elif method == "thread/start":
        send({"id": rid, "result": {"thread": {"id": "th_1"}}})
    elif method == "turn/start":
        send({"id": rid, "result": {"turn": {"id": "tu_1", "status": "inProgress"}}})
        play_turn(params["threadId"], "tu_1")
    elif method == "account/login/start":
        login = SCENARIO.get("login") or {}
        if login.get("refuse"):
            send({"id": rid, "error": {"code": -32000, "message": login["refuse"]}})
            continue
        send(
            {
                "id": rid,
                "result": {
                    "type": "chatgptDeviceCode",
                    "loginId": "lg_1",
                    "verificationUrl": login.get("url", ""),
                    "userCode": login.get("code", ""),
                },
            }
        )
        if login.get("success"):
            (HOME / "auth.json").write_text('{"tokens": {"access_token": "x"}}')
            notify("account/login/completed", {"loginId": "lg_1", "success": True, "error": None})
    elif rid is not None and method:
        send({"id": rid, "result": {}})
