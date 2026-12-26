"""Codex as the coder's engine (CODER_ENGINE=codex, docs/jobs.md): the same jobs, the same
container, the same freedom inside it as Claude Code, on the user's ChatGPT plan or an
OpenAI API key.

A turn is one `codex exec` in the job's folder, with no sandbox of Codex's own and no
approval to ask for: like Claude Code in "dontAsk" mode with its shell, it runs commands,
edits files and searches the web freely inside this container, which is the boundary (its
own network, no secret of the agent's, the GitHub token's scope). A follow-up resumes the
same Codex session. The house rules (agents/coder.md) are its developer instructions; the
repository's own AGENTS.md applies as Codex reads it. The commands it runs see the
container's environment (GH_TOKEN for git and gh) minus the coder's own secrets.

Codex itself is not in the image: it is downloaded at its first use into the volume,
pinned and checked exactly as the agent's engines are (lineup_agent.engine_cli, copied
into the image). Its login lives in CODEX_HOME, on the volume too: the ChatGPT sign-in,
done once with `python -m coder.codex login` (a device code to type in a browser), or
CODEX_API_KEY (JOBS_OPENAI_API_KEY in .env).
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
import signal
import subprocess
import sys
from collections.abc import AsyncIterator, Callable
from pathlib import Path
from typing import Any

from coder.hidden import CODEX_KEY, HIDDEN
from lineup_agent.engine_cli import CODEX, codex_catalog, install

WORK = Path(os.environ.get("CODER_WORK", "/work"))
HOME = Path(os.environ.get("CODEX_HOME", str(WORK / ".codex")))
ENGINES = Path(os.environ.get("CODER_ENGINES", str(WORK / ".engines")))
API_KEY = CODEX_KEY
# Codex's default excludes (any name with KEY, SECRET or TOKEN) are off, or git and gh would
# lose GH_TOKEN: the coder's own secrets are named instead.
CONFIG = (
    'shell_environment_policy.inherit="all"',
    "shell_environment_policy.ignore_default_excludes=true",
    f"shell_environment_policy.exclude={json.dumps(list(HIDDEN))}",
    # Claude Code's coder has WebFetch; Codex's own search reads pages the same way.
    'web_search="live"',
    "mcp_servers={}",
    "check_for_update_on_startup=false",
    "analytics.enabled=false",
)
MAX_LINE = 64 * 1024 * 1024
STOP_SECONDS = 10
NOT_SIGNED_IN = (
    "Codex is not signed in in the coder. On the server, run "
    "`scripts/dc exec coder python -m coder.codex login` and type the code it gives at the "
    "address it gives (a ChatGPT plan with device code sign-in allowed), or set "
    "JOBS_OPENAI_API_KEY in .env and restart the coder."
)

_program: Path | None = None


def program() -> Path:
    """Codex, installed in the volume and checked against its pin (blocking)."""
    global _program
    if _program is None or not _program.is_file():
        _program = install(CODEX, ENGINES)
    return _program


def signed_in() -> bool:
    return bool(os.environ.get(API_KEY)) or (HOME / "auth.json").is_file()


def argv(codex: Path, *, model: str, resume: str, rules: str, catalog: str = "") -> list[str]:
    """`codex exec` for a new session, `codex exec resume` for a follow-up; the prompt
    comes on stdin (a brief may be longer than one argument may be)."""
    flags = ["--json", "--dangerously-bypass-approvals-and-sandbox", "--skip-git-repo-check"]
    for item in (*CONFIG, *([catalog] if catalog else [])):
        flags += ["-c", item]
    if rules:
        # A TOML basic string: JSON's escapes are TOML's, non-ASCII left as it is.
        flags += ["-c", f"developer_instructions={json.dumps(rules, ensure_ascii=False)}"]
    if model:
        flags += ["-m", model]
    if resume:
        return [str(codex), "exec", "resume", *flags, resume, "-"]
    return [str(codex), "exec", *flags, "-"]


def environment() -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if k not in HIDDEN}
    env["CODEX_HOME"] = str(HOME)
    if key := os.environ.get(API_KEY):
        env[API_KEY] = key
    return env


class Client:
    """What Jobs.interrupt reaches during a turn: Codex is asked to stop (SIGINT), then
    ended if it doesn't."""

    def __init__(self, process: asyncio.subprocess.Process) -> None:
        self._process = process
        self.interrupted = False

    async def interrupt(self) -> None:
        self.interrupted = True
        if self._process.returncode is not None:
            return
        self._process.send_signal(signal.SIGINT)
        try:
            await asyncio.wait_for(self._process.wait(), STOP_SECONDS)
        except TimeoutError:
            with contextlib.suppress(ProcessLookupError):
                self._process.kill()


def events(line: dict[str, Any], state: dict[str, Any]) -> list[dict[str, Any]]:
    """One line of `codex exec --json` as the coder's plain events (coder/app.py run_turn):
    the session, what it said, the tools it used, the result."""
    kind = line.get("type")
    item = line.get("item") if isinstance(line.get("item"), dict) else {}
    if kind == "thread.started" and line.get("thread_id"):
        return [{"kind": "session", "text": str(line["thread_id"])}]
    if kind == "item.completed" and item.get("type") == "agent_message":
        text = str(item.get("text") or "").strip()
        if text:
            state["said"] = text
            return [{"kind": "said", "text": text}]
    if kind == "item.started" and item.get("type") in TOOLS:
        return [{"kind": "tool", "text": TOOLS[str(item["type"])]}]
    if kind == "item.completed" and item.get("type") == "file_change":
        return [{"kind": "tool", "text": TOOLS["file_change"]}]
    if kind == "turn.completed":
        state["done"] = True
        return [{"kind": "result", "text": "", "is_error": False}]
    if kind == "turn.failed":
        state["done"] = True
        error = line.get("error") if isinstance(line.get("error"), dict) else {}
        message = str(error.get("message") or state.get("error") or "Codex failed")
        return [{"kind": "result", "text": message, "is_error": True}]
    if kind == "error":
        state["error"] = str(line.get("message") or "")
    return []


# What the coder's events call each kind of work, like Claude Code's tool names.
TOOLS = {
    "command_execution": "shell",
    "file_change": "edit",
    "web_search": "web_search",
    "mcp_tool_call": "mcp",
    "todo_list": "plan",
}


async def run_turn(
    prompt: str,
    cwd: str,
    resume: str,
    keep: Callable[[Any], None] | None = None,
    *,
    model: str = "",
    rules: str = "",
) -> AsyncIterator[dict[str, Any]]:
    """One Codex turn, as the same plain events as a Claude Code turn."""
    if not signed_in():
        yield {"kind": "result", "text": NOT_SIGNED_IN, "is_error": True}
        return
    if model.startswith("claude-"):
        model = ""
    codex = await asyncio.to_thread(program)
    await asyncio.to_thread(HOME.mkdir, parents=True, exist_ok=True)
    # Without it, the model would have no tool to code with (engine_cli.DIRECT_TOOLS).
    catalog = await asyncio.to_thread(codex_catalog, [str(codex)], environment(), HOME)
    process = await asyncio.create_subprocess_exec(
        *argv(codex, model=model, resume=resume, rules=rules, catalog=catalog),
        cwd=cwd,
        env=environment(),
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        limit=MAX_LINE,
    )
    client = Client(process)
    if keep is not None:
        keep(client)
    errors: list[str] = []

    async def drain() -> None:
        assert process.stderr is not None
        async for raw in process.stderr:
            errors.append(raw.decode(errors="replace").rstrip())
            del errors[:-20]

    reading = asyncio.create_task(drain())
    state: dict[str, Any] = {}
    try:
        assert process.stdin is not None and process.stdout is not None
        process.stdin.write(prompt.encode())
        await process.stdin.drain()
        process.stdin.close()
        async for raw in process.stdout:
            try:
                line = json.loads(raw)
            except ValueError:
                continue
            if isinstance(line, dict):
                for event in events(line, state):
                    yield event
        await process.wait()
        await reading
    finally:
        if process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                process.kill()
            await process.wait()
        reading.cancel()
    if not state.get("done"):
        if client.interrupted:
            yield {"kind": "result", "text": "", "is_error": False}
        else:
            why = state.get("error") or "\n".join(errors[-5:]) or f"exit {process.returncode}"
            yield {"kind": "result", "text": f"Codex stopped: {why}", "is_error": True}


def main(args: list[str]) -> int:
    """`python -m coder.codex login`: the ChatGPT sign-in, a device code typed in a
    browser, kept in CODEX_HOME on the volume; `status`: who Codex is signed in as."""
    command = args[0] if args else "status"
    if command not in {"login", "status"}:
        print("usage: python -m coder.codex [login|status]", file=sys.stderr)
        return 2
    codex = str(program())
    HOME.mkdir(parents=True, exist_ok=True)
    run = [codex, "login", "--device-auth" if command == "login" else "status"]
    return subprocess.call(run, env=environment())  # noqa: S603 (the pinned program)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
