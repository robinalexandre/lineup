"""OpenCode as the coder's engine (CODER_ENGINE=opencode, docs/jobs.md): the same jobs, the
same container, for a model of any provider: Gemini, Mistral, OpenRouter, Groq, an Ollama or
another server of the user's.

A turn is one `opencode run` in the job's folder, every permission granted: this container is
the boundary, as for Codex (coder/codex.py). A follow-up resumes the same OpenCode session.
The house rules (agents/coder.md) are given as an instructions file; the repository's own
AGENTS.md and OpenCode configuration apply too, but this one's provider and key win over them.

OpenCode is downloaded at its first use into the volume, pinned and checked like the agent's
engines (lineup_agent.engine_cli). The provider's key (JOBS_LLM_API_KEY in .env, given to the
coder only) is handed over as a file's path, so it is not in the environment of the commands.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
from collections.abc import AsyncIterator, Callable
from pathlib import Path
from typing import Any

from coder.codex import MAX_LINE, Client
from lineup_agent.engine_cli import OPENCODE, install

WORK = Path(os.environ.get("CODER_WORK", "/work"))
HOME = Path(os.environ.get("OPENCODE_HOME", str(WORK / ".opencode")))
ENGINES = Path(os.environ.get("CODER_ENGINES", str(WORK / ".engines")))
PROVIDER = "CODER_LLM_PROVIDER"
API_KEY = "CODER_LLM_API_KEY"
BASE_URL = "CODER_LLM_BASE_URL"
MODEL = "CODER_LLM_MODEL"
# The coder's own secrets, kept out of what OpenCode and its commands see.
HIDDEN = (
    "CODER_TOKEN",
    API_KEY,
    "CODEX_API_KEY",
    "OPENAI_API_KEY",
    "ANTHROPIC_API_KEY",
    "CLAUDE_CODE_OAUTH_TOKEN",
)
# LLM_PROVIDER's names where OpenCode has its own; the rest is a server given by its address.
KNOWN = {
    "anthropic": "anthropic",
    "openai": "openai",
    "gemini": "google",
    "mistral": "mistral",
    "groq": "groq",
    "openrouter": "openrouter",
}
LOCAL = "local"
# OpenCode tries a provider that doesn't answer again and again, by itself for ever.
MAX_ATTEMPTS = 6
NOT_SET = (
    "OpenCode has no model in the coder. On the server, set JOBS_LLM_PROVIDER, "
    "JOBS_LLM_API_KEY and JOBS_LLM_MODEL in .env (for a server of your own, "
    "JOBS_LLM_BASE_URL and JOBS_LLM_MODEL), then restart the coder."
)

_program: Path | None = None


def program() -> Path:
    """OpenCode, installed in the volume and checked against its pin (blocking)."""
    global _program
    if _program is None or not _program.is_file():
        _program = install(OPENCODE, ENGINES)
    return _program


def _given(name: str) -> str:
    return os.environ.get(name, "").strip()


def provider() -> str:
    return KNOWN.get(_given(PROVIDER).lower(), LOCAL)


def ready(model: str) -> bool:
    if provider() == LOCAL:
        return bool(_given(BASE_URL) and model)
    return bool(_given(API_KEY))


def chosen(model: str) -> str:
    """The job's model, or the coder's own: a Claude name left from the defaults of
    JOBS_MODEL_* means nothing to another provider."""
    if model.startswith("claude-") and provider() != "anthropic":
        model = ""
    return model or _given(MODEL)


def config(model: str, key: Path, rules: Path | None) -> dict[str, Any]:
    name = provider()
    options: dict[str, Any] = {}
    if _given(API_KEY):
        options["apiKey"] = f"{{file:{key}}}"
    if _given(BASE_URL):
        options["baseURL"] = _given(BASE_URL)
    entry: dict[str, Any] = {"options": options}
    if model:
        # Known to OpenCode or not (a model of this week, one of the user's own server).
        entry["models"] = {model: {}}
    if name == LOCAL:
        entry |= {"npm": "@ai-sdk/openai-compatible", "name": "Your server"}
    wanted: dict[str, Any] = {
        "autoupdate": False,
        "share": "disabled",
        "enabled_providers": [name],
        # Nobody is there to answer.
        "permission": {"question": "deny"},
        "provider": {name: entry},
    }
    if rules is not None:
        wanted["instructions"] = [str(rules)]
    if model:
        wanted |= {"model": f"{name}/{model}", "small_model": f"{name}/{model}"}
    return wanted


def argv(opencode: Path, *, model: str, resume: str) -> list[str]:
    """`opencode run`, with a server of its own that ends with it; the prompt on stdin."""
    line = [str(opencode), "run", "--standalone", "--format", "json", "--auto"]
    if model:
        line += ["-m", f"{provider()}/{model}"]
    if resume:
        line += ["-s", resume]
    return line


def environment(wanted: dict[str, Any]) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if k not in HIDDEN}
    for name in ("DATA", "CONFIG", "CACHE", "STATE"):
        env[f"XDG_{name}_HOME"] = str(HOME / name.lower())
    env["OPENCODE_CONFIG_CONTENT"] = json.dumps(wanted)
    env["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
    return env


def prepare(rules: str) -> tuple[Path, Path | None]:
    """The key's file and the rules', written for this turn."""
    HOME.mkdir(parents=True, exist_ok=True, mode=0o700)
    key = HOME / "key"
    with os.fdopen(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as out:
        out.write(_given(API_KEY))
    if not rules:
        return key, None
    file = HOME / "rules.md"
    file.write_text(rules, encoding="utf-8")
    return key, file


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
    key, file = await asyncio.to_thread(prepare, rules)
    process = await asyncio.create_subprocess_exec(
        *argv(opencode, model=model, resume=resume),
        cwd=cwd,
        env=environment(config(model, key, file)),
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
