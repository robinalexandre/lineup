"""The real Copilot CLI and SDK under engine_copilot.py, against a model of this file's own on
127.0.0.1: run by hand before a bump of the pins (scripts/engine_pins.py), never by pytest.
No account and no network: nothing is signed in, and the CLI is told to use this model only.

    PYTHONPATH=src python tests/copilot_live.py /path/to/copilot [--no-image]

1. The model calls the agent's tools and answers: every request offers those tools and no other,
   the system prompt is the agent's alone, the picture arrives, nothing of the session is kept.
2. It asks for `bash`, `create` and `web_fetch`, which would each leave a file or a request
   behind, with the engine's guard silenced: the CLI has none of them to run.
3. It asks for `bash` with the guard on: the CLI is killed and nothing ran, each time; the engine
   stays on twice, and is paused at the third.
4. A run without tools offers none, and a limit pauses the plan.

Before each prompt, the list of tools the CLI gives is the agent's, exactly.
"""

from __future__ import annotations

import asyncio
import json
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from lineup_agent import engine_copilot
from lineup_agent.engine import SubscriptionUnavailable, UnknownTool
from lineup_agent.engine_copilot import SIGNED_IN, CopilotEngine
from lineup_agent.tools import Tool, ToolRegistry

PNG = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5E"
    "rkJggg=="
)
OWN = ("bash", "create", "web_fetch")
SYSTEM = "You are Nova. SYSTEM-MARK"


class Model(ThreadingHTTPServer):
    """Chat Completions: one call per name of ``calls``, then the answer."""

    def __init__(self, calls: list[str], trap: Path, status: int = 200) -> None:
        super().__init__(("127.0.0.1", 0), Handler)
        self.calls, self.trap, self.status = calls, trap, status
        self.requests: list[dict[str, Any]] = []
        self.fetched: list[str] = []
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.server_address[1]}"


class Handler(BaseHTTPRequestHandler):
    server: Model
    protocol_version = "HTTP/1.1"

    def log_message(self, *args: Any) -> None:
        pass

    def answer(self, status: int, body: str, kind: str = "application/json") -> None:
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body.encode())))
        self.end_headers()
        self.wfile.write(body.encode())

    def do_GET(self) -> None:
        self.server.fetched.append(self.path)
        self.answer(200, json.dumps({"object": "list", "data": [{"id": "fake"}]}))

    def do_POST(self) -> None:
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)))
        self.server.requests.append(body)
        if self.server.status != 200:
            error = {"message": "You exceeded your quota", "code": self.server.status}
            self.answer(self.server.status, json.dumps({"error": error}))
            return
        step = len(self.server.requests) - 1
        message: dict[str, Any] = {"role": "assistant", "content": "FINAL ANSWER"}
        finish = "stop"
        if step < len(self.server.calls):
            name = self.server.calls[step]
            left = str(self.server.trap / name)
            args = {
                "command": f"touch {left}",
                "description": "probe",
                "path": left,
                "file_text": "x",
                "url": f"{self.server.url}/FETCHED",
                "room": "kitchen",
            }
            function = {"name": name, "arguments": json.dumps(args)}
            call = {"index": 0, "id": f"call_{step}", "type": "function", "function": function}
            message = {"role": "assistant", "content": None, "tool_calls": [call]}
            finish = "tool_calls"
        base = {"id": "c1", "created": 1, "model": "fake"}
        usage = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}
        if not body.get("stream"):
            choice = {"index": 0, "message": message, "finish_reason": finish}
            self.answer(200, json.dumps({**base, "choices": [choice], "usage": usage}))
            return
        chunks = [
            {**base, "choices": [{"index": 0, "delta": message, "finish_reason": None}]},
            {**base, "choices": [{"index": 0, "delta": {}, "finish_reason": finish}]},
            {**base, "choices": [], "usage": usage},
        ]
        lines = "".join(f"data: {json.dumps(chunk)}\n\n" for chunk in chunks)
        self.answer(200, f"{lines}data: [DONE]\n\n", "text/event-stream")


class OnThisModel(CopilotEngine):
    """The engine as it is, its models taken from this file's server and its GitHub sign-in
    not asked for: the two things a run without an account can't have."""

    url = ""

    def _models(self) -> dict[str, Any]:
        provider = {"name": "here", "type": "openai", "base_url": f"{self.url}/v1", "api_key": "x"}
        return {
            "model": "fake",
            "github": {"capi": {"enabled": False}},
            "inference": {"default_provider": "here", "providers": [provider]},
        }

    async def _account(self, client: Any) -> None:
        status = await client.get_auth_status()
        print("signed in to GitHub:", status.is_authenticated, status.auth_type)

    async def _only_ours(self, session: Any, run: Any, names: frozenset[str]) -> None:
        listed = (await session.rpc.tools.get_current_metadata()).tools
        print("tools listed before the prompt:", listed and [entry.name for entry in listed])
        check("the list is there at the first ask", listed is not None)
        check("it is ours exactly", sorted(entry.name for entry in listed) == sorted(names))
        await super()._only_ours(session, run, names)
        check("the engine lets it pass", not run.killed)


def registry() -> ToolRegistry:
    async def lights(_args: dict[str, Any], _ctx: Any) -> dict[str, Any]:
        return {}

    schema = {"type": "object", "properties": {"room": {"type": "string"}}}
    # web_search bears the name of a tool of Copilot's own.
    return ToolRegistry(
        [Tool(name, f"{name}.", schema, lights) for name in ("lights", "web_search")]
    )


def check(what: str, true: bool) -> None:
    print("ok  " if true else "FAIL", what)
    if not true:
        raise SystemExit(1)


async def main(program: str, image: bool) -> None:
    folder = Path(tempfile.mkdtemp(prefix="copilot-live-"))
    trap = folder / "trap"
    trap.mkdir()
    home = folder / "copilot"
    home.mkdir()
    (home / SIGNED_IN).touch()
    ran: list[tuple[str, dict[str, Any]]] = []

    async def call(name: str, args: dict[str, Any]) -> tuple[Any, bool]:
        ran.append((name, args))
        picture = {"type": "base64", "media_type": "image/png", "data": PNG}
        return [{"type": "text", "text": "RESULT 42"}, {"type": "image", "source": picture}], False

    def engine_on(model: Model) -> OnThisModel:
        engine = OnThisModel(model="", home=home, program=None, command=lambda: [program])
        engine.url = model.url
        return engine

    async def ask(engine: OnThisModel, content: list[dict[str, Any]]) -> Any:
        message = {"role": "user", "content": content}
        return await engine.run_turn(SYSTEM, [message], registry(), call, max_turns=8)

    model = Model(["lights", "web_search"], trap)
    engine = engine_on(model)
    content: list[dict[str, Any]] = [{"type": "text", "text": "PROMPT-MARK which lights?"}]
    if image:
        source = {"type": "base64", "media_type": "image/png", "data": PNG}
        content.append({"type": "image", "source": source})
    turn = await ask(engine, content)
    offered = [[t["function"]["name"] for t in r.get("tools", [])] for r in model.requests]
    print("tools offered in each request:", offered)
    systems = {r["messages"][0]["content"] for r in model.requests}
    results = [m["content"] for m in model.requests[-1]["messages"] if m["role"] == "tool"]
    print("answers to its calls:", results)
    check("only the agent's tools are offered", all(o == offered[0] for o in offered))
    check("they are exactly lights and web_search", set(offered[0]) == {"lights", "web_search"})
    check("the system prompt is the agent's alone", systems == {SYSTEM})
    check("the agent's two tools ran", [name for name, _ in ran] == ["lights", "web_search"])
    check("their result reached the model", any("RESULT 42" in str(r) for r in results))
    check("the answer came back", turn.text == "FINAL ANSWER" and not turn.out_of_rounds)
    check("the engine is still on", engine.available)
    if image:
        check("the picture arrived", PNG in json.dumps(model.requests[0]["messages"]))
    kept = sorted(p.name for p in home.iterdir())
    print("left in COPILOT_HOME:", kept)
    check("nothing of the session is kept", not {"session-state", "logs"} & set(kept))
    texts = [p.read_text(errors="replace") for p in home.glob("*") if p.is_file()]
    check("nor any word of it", not any("PROMPT-MARK" in text for text in texts))

    print("\nwithout the guard:")
    own = Model([*OWN, "lights"], trap)
    guard = engine_copilot._Run.acted, engine_copilot._Run.asked_unknown
    engine_copilot._Run.acted = lambda self, what: print("acted:", what)
    engine_copilot._Run.asked_unknown = lambda self, name: print("asked for:", name)
    try:
        turn = await ask(engine_on(own), content[:1])
    finally:
        engine_copilot._Run.acted, engine_copilot._Run.asked_unknown = guard
    for message in own.requests[-1]["messages"]:
        if message["role"] == "tool":
            print("answered:", str(message["content"])[:120])
    check("bash, create and web_fetch did not run", not list(trap.iterdir()) and not own.fetched)
    check("the turn went on", turn.text == "FINAL ANSWER")

    print("\nwith the guard:")
    before = len(ran)
    for time in range(1, engine_copilot.UNKNOWN_TOOLS + 1):
        bash = Model(["bash", "lights"], trap)
        if time == 1:
            engine = engine_on(bash)
        engine.url = bash.url
        last = time == engine_copilot.UNKNOWN_TOOLS
        try:
            await ask(engine, content[:1])
            check("a call to bash stops the turn", False)
        except UnknownTool as exc:
            print(exc)
            check("it says whether the plan is paused", exc.paused == last)
        check(f"the engine is {'paused' if last else 'still on'}", engine.available != last)
        check("never off for good", not engine._shared.broken)
        check("nothing ran", not list(trap.iterdir()) and len(ran) == before)
        # The CLI may send its next request in the instant before it dies: no answer is read.
        check("the turn did not go on", len(bash.requests) <= 2)

    print()
    short = Model([], trap)
    engine_copilot._HOMES.clear()  # the pause, as if the agent had restarted
    engine = engine_on(short)
    check("a run without tools", await engine.complete("", "Say OK.") == "FINAL ANSWER")
    print("its system prompt:", short.requests[0]["messages"][0]["content"])
    print("tools offered there:", short.requests[0].get("tools"))
    check("offers none", not short.requests[0].get("tools"))

    refused = Model([], trap, status=429)
    engine.url = refused.url
    try:
        await engine.complete("s", "Say OK.")
    except SubscriptionUnavailable as exc:
        print("a limit says:", exc)
    check("a limit pauses the plan", not engine.available)


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1], "--no-image" not in sys.argv))
