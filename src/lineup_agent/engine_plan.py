"""What the engines of a plan that run the vendor's own command-line agent share: Codex on a
ChatGPT plan (engine_codex.py) and Copilot on a GitHub Copilot plan (engine_copilot.py). The
files of a message as text and pictures, the turn kept as API messages, how long a turn may
take, and the device-code sign-in."""

from __future__ import annotations

import asyncio
import base64
import logging
from collections.abc import Callable, Coroutine, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from lineup_agent.engine import (
    EngineNeedsLogin,
    EngineTurn,
    Progress,
    SubscriptionUnavailable,
)
from lineup_agent.pdf_reading import as_blocks

log = logging.getLogger(__name__)

# Claude Code's tool a server run may ask for (engine.ClaudeCodeEngine's builtin): Read of a
# picture or a PDF is its content attached to the message (attached), so nothing is opened.
READ = "Read"
PICTURES = {
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".gif": "image/gif",
    ".webp": "image/webp",
}
# Of one PDF: as many as the drives' OCR takes (drive_content.MAX_OCR_PAGES).
MAX_SCANNED_PAGES = 40
TURN_SECONDS = 600
USUAL_ROUNDS = 30
ROUND_SECONDS = 30
LOGIN_SECONDS = 15 * 60
OUT_OF_ROUNDS = "Out of rounds: answer now."


def run_seconds(turn_seconds: float, max_turns: int) -> float:
    """A run of many rounds (a startup review, a long navigation) gets longer."""
    return turn_seconds + ROUND_SECONDS * max(0, max_turns - USUAL_ROUNDS)


def check_files(name: str, builtin: Sequence[str], files: dict[str, bytes] | None) -> None:
    if READ in builtin and not files:
        raise SubscriptionUnavailable(f"{name} has no file to read here")
    if files and not all(Path(file).suffix.lower() in {*PICTURES, ".pdf"} for file in files):
        raise SubscriptionUnavailable(f"{name} reads only pictures and PDFs here")


async def attached(prompt: str, files: dict[str, bytes]) -> tuple[str, dict[str, bytes]]:
    """The prompt and the pictures that go with it, in their order: a PDF becomes its text in
    the prompt and its scanned pages as pictures (pdf_reading.py)."""
    pictures: dict[str, bytes] = {}
    listed: list[str] = []
    documents: list[str] = []

    def attach(label: str, extension: str, data: bytes) -> None:
        listed.append(f"- picture {len(pictures) + 1}: {label}")
        pictures[f"{len(pictures) + 1}{extension}"] = data

    for name, data in files.items():
        if Path(name).suffix.lower() != ".pdf":
            attach(Path(name).name, Path(name).suffix.lower(), data)
            continue
        label = name
        for block in await as_blocks(name, data, MAX_SCANNED_PAGES):
            if block["type"] == "text":
                documents.append(block["text"])
                label = block["text"].strip("[:]")
            else:
                attach(label, ".jpg", base64.b64decode(block["source"]["data"]))
    parts = [prompt, *documents]
    if listed:
        parts.append("Pictures attached, in this order:\n" + "\n".join(listed))
    return "\n\n".join(parts), pictures


class TurnLog:
    """What a turn said and did, as API messages (engine.EngineTurn)."""

    def __init__(self, progress: Progress | None) -> None:
        self.turn = EngineTurn("")
        self.said: list[str] = []
        self.progress = progress
        self.calls = 0

    def text(self, text: str) -> None:
        if text.strip():
            self.said.append(text.strip())
            self.turn.text = text.strip()

    async def called(self, call_id: str, name: str, args: dict[str, Any]) -> None:
        content: list[dict[str, Any]] = [{"type": "text", "text": t} for t in self.said]
        if self.said and self.progress:
            try:
                await self.progress(" ".join(self.said))
            except Exception:
                log.warning("Could not send a progress update", exc_info=True)
        self.said = []
        content.append({"type": "tool_use", "id": call_id, "name": name, "input": args})
        self.turn.messages.append({"role": "assistant", "content": content})

    def result(self, call_id: str, content: Any, is_error: bool) -> None:
        self.turn.messages.append(
            {
                "role": "user",
                "content": [
                    {
                        "type": "tool_result",
                        "tool_use_id": call_id,
                        "content": content,
                        **({"is_error": True} if is_error else {}),
                    }
                ],
            }
        )

    def finish(self) -> EngineTurn:
        text = " ".join(self.said) or self.turn.text or "(stopped)"
        self.turn.messages.append(
            {"role": "assistant", "content": [{"type": "text", "text": text}]}
        )
        return self.turn


@dataclass
class DeviceLogin:
    url: str
    code: str
    expires: float
    task: asyncio.Task[None]


# The sign-in under way, per folder the login is kept in: one, whichever engine (model) asks.
LOGINS: dict[str, DeviceLogin] = {}
_ASKING: dict[str, asyncio.Lock] = {}
Shown = asyncio.Future[tuple[str, str]]


async def device_sign_in(
    plan: str,
    home: Path,
    clock: Callable[[], float],
    login: Callable[[Shown], Coroutine[Any, Any, None]],
) -> EngineNeedsLogin:
    """The device-code sign-in: started once, its page and code given to whoever asks while
    the code is valid. ``login`` runs it to its end and says the page and the code through the
    future it is given."""
    async with _ASKING.setdefault(str(home), asyncio.Lock()):
        return await _device_sign_in(plan, home, clock, login)


async def _device_sign_in(
    plan: str,
    home: Path,
    clock: Callable[[], float],
    login: Callable[[Shown], Coroutine[Any, Any, None]],
) -> EngineNeedsLogin:
    under_way = LOGINS.get(str(home))
    if under_way is not None and not under_way.task.done() and clock() < under_way.expires:
        return EngineNeedsLogin(under_way.url, under_way.code)
    if under_way is not None:
        under_way.task.cancel()
    shown: Shown = asyncio.get_running_loop().create_future()
    task = asyncio.create_task(login(shown))
    try:
        url, code = await asyncio.wait_for(asyncio.shield(shown), 60)
    except Exception as exc:
        task.cancel()
        log.warning("The %s sign-in could not start: %s", plan, exc)
        return EngineNeedsLogin(error=str(exc) or type(exc).__name__)
    LOGINS[str(home)] = DeviceLogin(url, code, clock() + LOGIN_SECONDS, task)
    log.info("%s sign-in started: the code is in the reply to the user", plan)
    return EngineNeedsLogin(url, code)
