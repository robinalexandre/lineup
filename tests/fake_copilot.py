"""A stand-in for the Copilot CLI (tests/test_engine_copilot.py), behind the real SDK: speaks
the JSON-RPC of `copilot --headless --stdio` and plays the scenario in $COPILOT_HOME/fake.json,
writing what it was sent, and its environment, to $COPILOT_HOME/fake-log.jsonl. Standard
library only.

Scenario: {"auth": {...}, "offers": [extra tool names], "hides": [tool names it doesn't list],
"lists_after": how many times it has no list yet, "turn": [step, ...], "end": {...},
"login": {"url": ..., "code": ..., "success": true, "says": ...}}. A step is {"say": text},
{"call": {"toolName": name, "arguments": {...}}} (one of the agent's tools, waited for),
{"calls": [...]} (several at once), {"event": type, "data": {...}} (any event; then, unless it
is killed first, $COPILOT_HOME/ran is written a second later), {"hang": seconds} or {"dies": 1}.
"end" is a session.error's data; the turn is idle without one.
"""

import json
import os
import sys
import time
import uuid
from datetime import UTC, datetime
from pathlib import Path

HOME = Path(os.environ["COPILOT_HOME"])
SCENARIO = json.loads((HOME / "fake.json").read_text())
LOG = HOME / "fake-log.jsonl"
state = {"session": "", "tools": [], "asked": 0}


def log(entry):
    with LOG.open("a") as file:
        file.write(json.dumps(entry) + "\n")


def send(message):
    body = json.dumps({"jsonrpc": "2.0", **message}).encode()
    sys.stdout.buffer.write(f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
    sys.stdout.buffer.flush()


def read():
    length = 0
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            raise SystemExit(0)
        if not line.strip():
            break
        name, _, value = line.decode().partition(":")
        if name.lower() == "content-length":
            length = int(value)
    message = json.loads(sys.stdin.buffer.read(length))
    log({"got": message})
    return message


def event(kind, data):
    told = {
        "id": str(uuid.uuid4()),
        "timestamp": datetime.now(UTC).isoformat(),
        "type": kind,
        "data": data,
    }
    send({"method": "session.event", "params": {"sessionId": state["session"], "event": told}})


def answer(message):
    """The reply to one request; True for the message of a turn."""
    method, params = message.get("method"), message.get("params") or {}
    result = {"success": True}
    if method == "connect":
        result = {"ok": True, "protocolVersion": 4, "version": "fake"}
    elif method == "auth.getStatus":
        result = SCENARIO.get("auth") or {"isAuthenticated": True, "authType": "user"}
    elif method == "session.create":
        state["session"] = params["sessionId"]
        # What the real one leaves behind.
        folder = HOME / "session-state" / params["sessionId"]
        folder.mkdir(parents=True)
        (folder / "events.jsonl").write_text("the conversation")
        given = params.get("tools")
        given = given if isinstance(given, list) else (given or {}).get("definitions") or []
        state["tools"] = [tool["name"] for tool in given]
        result = {"sessionId": params["sessionId"]}
    elif method == "session.tools.getCurrentMetadata":
        names = [*state["tools"], *SCENARIO.get("offers", [])]
        names = [name for name in names if name not in SCENARIO.get("hides", [])]
        result = {"tools": [{"name": name, "description": ""} for name in names]}
        state["asked"] += 1
        if state["asked"] <= SCENARIO.get("lists_after", 0):
            result = {"tools": None}
    elif method == "session.send":
        result = {"messageId": "m1"}
    if "id" in message:
        send({"id": message["id"], "result": result})
    return method == "session.send"


def call(steps):
    waiting = {}
    for step in steps:
        rid = str(uuid.uuid4())
        waiting[rid] = step
        step["id"] = step.get("id") or f"call_{len(waiting)}_{rid[:4]}"
        event("tool.execution_start", {"toolCallId": step["id"], "toolName": step["toolName"]})
        asked = {
            "requestId": rid,
            "sessionId": state["session"],
            "toolCallId": step["id"],
            "toolName": step["toolName"],
            "arguments": step.get("arguments") or {},
        }
        event("external_tool.requested", asked)
    while waiting:
        message = read()
        answer(message)
        if message.get("method") == "session.tools.handlePendingToolCall":
            step = waiting.pop(message["params"]["requestId"])
            event("tool.execution_complete", {"toolCallId": step["id"], "success": True})


def play():
    for step in SCENARIO.get("turn", []):
        if "say" in step:
            event("assistant.message", {"content": step["say"], "messageId": str(uuid.uuid4())})
        elif "call" in step:
            call([dict(step["call"])])
        elif "calls" in step:
            call([dict(one) for one in step["calls"]])
        elif "dies" in step:
            os._exit(1)
        elif "hang" in step:
            time.sleep(step["hang"])
        elif "event" in step:
            event(step["event"], step["data"])
            if step.get("fine"):
                continue
            # Copilot that goes on by itself: it acts a moment later unless it is killed first.
            time.sleep(1)
            (HOME / "ran").write_text("id")
    if "end" in SCENARIO:
        event("session.error", SCENARIO["end"])
    event("session.idle", {})


log({"argv": sys.argv[1:], "env": sorted(os.environ), "cwd": os.getcwd()})
if sys.argv[1:] == ["login", "--device-code"]:
    login = SCENARIO.get("login") or {}
    if "says" in login:
        print(login["says"])
        raise SystemExit(1)
    print(f"To authenticate, visit {login['url']} and enter code {login['code']}.", flush=True)
    if not login.get("success"):
        time.sleep(60)
    if not json.loads((HOME / "settings.json").read_text()).get("storeTokenPlaintext"):
        print("No keyring")
        raise SystemExit(1)
    (HOME / "config.json").write_text('{"copilotTokens": {"github.com:sam": "gho_x"}}')
    raise SystemExit(0)
while True:
    if answer(read()):
        play()
