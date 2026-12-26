"""OpenCode as the coder's engine (CODER_ENGINE=opencode, docs/jobs.md): the same jobs, the
same container, for a model of any provider: Gemini, Mistral, OpenRouter, Groq, an Ollama or
another server of the user's.

A turn is one `opencode run` in the job's folder, every permission granted: this container is
the boundary, as for Codex (coder/codex.py). A follow-up resumes the same OpenCode session.
The house rules (agents/coder.md) are given as an instructions file, and the repository's own
AGENTS.md as another. Nothing else of the repository configures OpenCode: an opencode.json,
a plugin or an MCP server committed there is not loaded, as its author could be anybody.

OpenCode is downloaded at its first use into the volume, pinned and checked like the agent's
engines (lineup_agent.engine_cli). The provider's key (JOBS_LLM_API_KEY in .env, given to the
coder only) is never given to it: a turn's requests go through coder/model_proxy.py, in the
jobs service, which adds the key.
"""

from __future__ import annotations

import asyncio
import contextlib
import ctypes
import json
import os
import sys
import tempfile
from collections.abc import AsyncIterator, Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from coder.codex import MAX_LINE, Client
from coder.hidden import HIDDEN, LLM_KEY
from coder.model_proxy import Upstream, opened
from lineup_agent.engine_cli import OPENCODE, install

WORK = Path(os.environ.get("CODER_WORK", "/work"))
HOME = Path(os.environ.get("OPENCODE_HOME", str(WORK / ".opencode")))
ENGINES = Path(os.environ.get("CODER_ENGINES", str(WORK / ".engines")))
PROVIDER = "CODER_LLM_PROVIDER"
API_KEY = LLM_KEY
BASE_URL = "CODER_LLM_BASE_URL"
MODEL = "CODER_LLM_MODEL"


CHAT = "@ai-sdk/openai-compatible"


@dataclass(frozen=True)
class Known:
    # OpenCode's name for it (its catalogue knows its models' limits), its address, the
    # header it takes the key in, and the package, in OpenCode's program, that speaks to it.
    id: str
    base_url: str
    header: str = "authorization"
    npm: str = CHAT


# LLM_PROVIDER's names where OpenCode has its own; the rest is a server given by its address.
# All but Anthropic are asked through the OpenAI-compatible chat they offer (llm.py).
KNOWN = {
    "anthropic": Known(
        "anthropic", "https://api.anthropic.com/v1", "x-api-key", "@ai-sdk/anthropic"
    ),
    "openai": Known("openai", "https://api.openai.com/v1"),
    "gemini": Known("google", "https://generativelanguage.googleapis.com/v1beta/openai"),
    "mistral": Known("mistral", "https://api.mistral.ai/v1"),
    "groq": Known("groq", "https://api.groq.com/openai/v1"),
    "openrouter": Known("openrouter", "https://openrouter.ai/api/v1"),
}
LOCAL = Known("local", "")
MAX_RULES_BYTES = 200_000
# OpenCode tries a provider that doesn't answer again and again, by itself for ever.
MAX_ATTEMPTS = 6
NOT_SET = (
    "OpenCode has no model in the coder. On the server, set JOBS_LLM_PROVIDER, "
    "JOBS_LLM_API_KEY and JOBS_LLM_MODEL in .env (for a server of your own, "
    "JOBS_LLM_BASE_URL and JOBS_LLM_MODEL), then restart the coder."
)

_program: Path | None = None
_key = ""
PR_SET_DUMPABLE = 4


def hold_key() -> None:
    """At the jobs service's start: the key out of the environment its children get, and, on
    Linux, out of /proc, where any process of this user could read what it was started with."""
    global _key
    key = os.environ.pop(API_KEY, "").strip()
    if not key:
        return
    _key = key
    if sys.platform == "linux":
        ctypes.CDLL(None, use_errno=True).prctl(PR_SET_DUMPABLE, 0, 0, 0, 0)


def program() -> Path:
    """OpenCode, installed in the volume and checked against its pin (blocking)."""
    global _program
    if _program is None or not _program.is_file():
        _program = install(OPENCODE, ENGINES)
    return _program


def _given(name: str) -> str:
    return os.environ.get(name, "").strip()


def key() -> str:
    return _key or _given(API_KEY)


def provider() -> Known:
    return KNOWN.get(_given(PROVIDER).lower(), LOCAL)


def upstream() -> Upstream:
    return Upstream(_given(BASE_URL) or provider().base_url, key(), provider().header)


def ready(model: str) -> bool:
    return bool(model and (_given(BASE_URL) if provider() == LOCAL else key()))


def chosen(model: str) -> str:
    """The job's model, or the coder's own: a Claude name left from the defaults of
    JOBS_MODEL_* means nothing to another provider."""
    if model.startswith("claude-") and provider().id != "anthropic":
        model = ""
    return model or _given(MODEL)


def config(model: str, address: str, given: str, instructions: list[str]) -> dict[str, Any]:
    """address, given: the turn's proxy and the key it asks for."""
    known = provider()
    name = f"{known.id}/{model}"
    return {
        "autoupdate": False,
        "share": "disabled",
        "enabled_providers": [known.id],
        "model": name,
        "small_model": name,
        # Nobody is there to answer.
        "permission": {"question": "deny"},
        "instructions": instructions,
        "provider": {
            known.id: {
                "npm": known.npm,
                "name": known.id,
                "options": {"baseURL": address, "apiKey": given},
                # Known to OpenCode or not (a model of this week, one of the user's server).
                "models": {model: {}},
            }
        },
    }


def argv(opencode: Path, *, model: str, resume: str) -> list[str]:
    """`opencode run`, with a server of its own that ends with it; the prompt on stdin."""
    line = [str(opencode), "run", "--standalone", "--format", "json", "--auto"]
    line += ["-m", f"{provider().id}/{model}"]
    if resume:
        line += ["-s", resume]
    return line


def environment(wanted: dict[str, Any], folder: Path) -> dict[str, str]:
    """folder: the turn's own. OpenCode's settings are read there, so what a job's command
    writes in them is gone with the turn; its sessions stay on the volume."""
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in HIDDEN and not k.startswith(("OPENCODE_", "CODER_LLM_"))
    }
    for name in ("DATA", "CACHE", "STATE"):
        env[f"XDG_{name}_HOME"] = str(HOME / name.lower())
    env["XDG_CONFIG_HOME"] = str(folder / "config")
    env["OPENCODE_CONFIG_CONTENT"] = json.dumps(wanted)
    env["OPENCODE_DISABLE_PROJECT_CONFIG"] = "1"
    env["OPENCODE_DISABLE_CLAUDE_CODE"] = "1"
    env["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
    return env


def instructions(rules: str, cwd: str, folder: Path) -> list[str]:
    """The house rules, then the repository's AGENTS.md (or its CLAUDE.md), copied: a file of
    the repository, never what a link there points to."""
    files = []
    if rules:
        (folder / "house-rules.md").write_text(rules, encoding="utf-8")
        files.append(str(folder / "house-rules.md"))
    for name in ("AGENTS.md", "CLAUDE.md"):
        own = Path(cwd) / name
        if own.is_file() and not own.is_symlink():
            (folder / name).write_bytes(own.read_bytes()[:MAX_RULES_BYTES])
            files.append(str(folder / name))
            break
    return files


# What the coder's events call each kind of work, like Claude Code's tool names.
TOOLS = {"bash": "shell", "shell": "shell", "write": "edit", "patch": "edit"}


def events(line: dict[str, Any], state: dict[str, Any]) -> list[dict[str, Any]]:
    """One line of `opencode run --format json` as the coder's plain events
    (coder/app.py run_turn)."""
    out: list[dict[str, Any]] = []
    session = line.get("sessionID")
    if session and state.get("session") != session:
        state["session"] = session
        out.append({"kind": "session", "text": str(session)})
    kind = line.get("type")
    part = line.get("part") if isinstance(line.get("part"), dict) else {}
    error = line.get("error") if isinstance(line.get("error"), dict) else {}
    if kind == "text":
        text = str(part.get("text") or "").strip()
        if text:
            out.append({"kind": "said", "text": text})
    elif kind == "tool_use":
        name = str(part.get("tool") or "tool")
        out.append({"kind": "tool", "text": TOOLS.get(name, name)})
    elif kind == "step_finish":
        state["error"] = ""
        state["done"] = part.get("reason") != "tool-calls"
    elif kind in ("error", "retry"):
        said = error.get("message") or (error.get("data") or {}).get("message")
        state["error"] = str(said or error.get("name") or "OpenCode failed")
        state["done"] = False
        if kind == "retry" and int(line.get("attempt") or 0) >= MAX_ATTEMPTS:
            state["give_up"] = True
    return out


async def run_turn(
    prompt: str,
    cwd: str,
    resume: str,
    keep: Callable[[Any], None] | None = None,
    *,
    model: str = "",
    rules: str = "",
) -> AsyncIterator[dict[str, Any]]:
    """One OpenCode turn, as the same plain events as a Claude Code turn."""
    model = chosen(model)
    if not ready(model):
        yield {"kind": "result", "text": NOT_SET, "is_error": True}
        return
    opencode = await asyncio.to_thread(program)
    await asyncio.to_thread(HOME.mkdir, parents=True, exist_ok=True, mode=0o700)
    with tempfile.TemporaryDirectory(prefix="turn-", dir=HOME) as folder:
        async with opened(upstream()) as (address, given):
            given_rules = await asyncio.to_thread(instructions, rules, cwd, Path(folder))
            wanted = config(model, address, given, given_rules)
            async for event in _played(
                argv(opencode, model=model, resume=resume),
                prompt,
                cwd,
                environment(wanted, Path(folder)),
                keep,
            ):
                yield event


async def _played(
    command: list[str],
    prompt: str,
    cwd: str,
    env: dict[str, str],
    keep: Callable[[Any], None] | None,
) -> AsyncIterator[dict[str, Any]]:
    process = await asyncio.create_subprocess_exec(
        *command,
        cwd=cwd,
        env=env,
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
            if state.get("give_up"):
                break
        if not state.get("give_up"):
            await process.wait()
            await reading
    finally:
        if process.returncode is None:
            # Ends its own server too, as an interrupt does.
            await client.interrupt()
        reading.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await reading
    if not state.get("give_up") and (state.get("done") or client.interrupted):
        yield {"kind": "result", "text": "", "is_error": False}
        return
    why = state.get("error") or "\n".join(errors[-5:]) or f"exit {process.returncode}"
    yield {"kind": "result", "text": f"OpenCode stopped: {why}", "is_error": True}
