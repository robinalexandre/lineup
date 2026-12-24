"""``claude setup-token`` run by the agent itself: a new year-long token of the user's Claude
plan, with no computer (claude_login.TokenLogin gives the page).

The command wants a terminal, so it gets a pseudo-terminal, wide enough that neither the
address nor the token is cut. It runs in an empty folder with none of the agent's settings in
its environment. The token is tried once before anything uses it, and never logged.
"""

from __future__ import annotations

import asyncio
import contextlib
import fcntl
import json
import logging
import os
import pty
import re
import shutil
import struct
import tempfile
import termios
import time
from collections.abc import Awaitable, Callable
from pathlib import Path

from lineup_agent.tools.base import ToolError

log = logging.getLogger(__name__)

VALID_SECONDS = 600
START_SECONDS = 40
FINISH_SECONDS = 60
TRY_SECONDS = 60
TRY_MODEL = "haiku"
MAX_BYTES = 1_000_000
ADDRESS = re.compile(rb"https://[^\s\x00-\x1f\x7f]+(?=[\s\x00-\x1f])")
TOKEN = re.compile(rb"(sk-ant-oat01-[A-Za-z0-9_-]{20,500})(?=[^A-Za-z0-9_-])")
REFUSED = re.compile(rb"OAuth\s*error", re.IGNORECASE)
CODE = re.compile(r"\A[!-~]{8,2048}\Z")
# Colours and cursor moves, which may stand in the middle of a line.
_ESCAPES = re.compile(rb"\x1b\[[0-9;?<=>]*[ -/]*[@-~]")


def _environment(folder: str) -> dict[str, str]:
    return {
        "PATH": os.environ.get("PATH", os.defpath),
        "HOME": folder,
        "CLAUDE_CONFIG_DIR": folder,
        "TERM": "xterm",
        "DISABLE_AUTOUPDATER": "1",
        "DISABLE_TELEMETRY": "1",
    }


class SetupToken:
    """One sign-in at a time; its address is given again while it waits for its code."""

    def __init__(self, program: Callable[[], Awaitable[Path | None]]) -> None:
        self._program = program
        self._process: asyncio.subprocess.Process | None = None
        self._terminal = -1
        self._folder = ""
        self._said = b""
        self._more = asyncio.Event()
        self._address = ""
        self._until = 0.0
        self._expiry: asyncio.TimerHandle | None = None
        self._lock = asyncio.Lock()

    async def start(self) -> str:
        async with self._lock:
            if self._waiting():
                return self._address
            self._stop()
            path = await self._program()
            if path is None:
                raise ToolError("Claude Code is not installed on the server yet.")
            try:
                await self._open(path)
                found = await self._until_said(ADDRESS, START_SECONDS)
            except (OSError, TimeoutError) as exc:
                self._stop()
                raise ToolError("claude setup-token gave no address.") from exc
            self._address = found[0].decode()
            self._until = time.monotonic() + VALID_SECONDS
            self._expiry = asyncio.get_running_loop().call_later(VALID_SECONDS, self._stop)
            return self._address

    async def finish(self, code: str) -> str | None:
        """The new token, tried once; None when Claude refused the code."""
        code = "".join(code.split())
        if not CODE.match(code):
            return None
        async with self._lock:
            if not self._waiting():
                raise ToolError("No Claude sign-in is waiting for a code.")
            self._said = b""
            try:
                os.write(self._terminal, code.encode() + b"\r")
                found = await self._until_said(TOKEN, FINISH_SECONDS, REFUSED)
            except (OSError, TimeoutError) as exc:
                raise ToolError("claude setup-token did not finish.") from exc
            finally:
                self._stop()
        if found.re is REFUSED:
            return None
        token = found[1].decode()
        if not await self._works(token):
            raise ToolError("The new Claude token does not work.")
        return token

    def _waiting(self) -> bool:
        process = self._process
        return process is not None and process.returncode is None and time.monotonic() < self._until

    async def _open(self, path: Path) -> None:
        self._folder = tempfile.mkdtemp(prefix="claude-setup-")
        self._said = b""
        self._terminal, inside = pty.openpty()
        try:
            fcntl.ioctl(inside, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 1000, 0, 0))
            os.set_blocking(self._terminal, False)
            self._process = await asyncio.create_subprocess_exec(
                str(path),
                "setup-token",
                stdin=inside,
                stdout=inside,
                stderr=inside,
                env=_environment(self._folder),
                cwd=self._folder,
                start_new_session=True,
            )
        finally:
            os.close(inside)
        asyncio.get_running_loop().add_reader(self._terminal, self._read)

    def _read(self) -> None:
        try:
            said = os.read(self._terminal, 65536)
        except BlockingIOError:
            return
        except OSError:
            said = b""
        if not said:
            asyncio.get_running_loop().remove_reader(self._terminal)
        self._said = (self._said + said)[-MAX_BYTES:]
        self._more.set()

    async def _until_said(self, *wanted: re.Pattern[bytes] | float) -> re.Match[bytes]:
        patterns = [w for w in wanted if isinstance(w, re.Pattern)]
        seconds = next(w for w in wanted if not isinstance(w, re.Pattern))
        async with asyncio.timeout(seconds):
            while True:
                self._more.clear()
                plain = _ESCAPES.sub(b"", self._said)
                for pattern in patterns:
                    if found := pattern.search(plain):
                        return found
                await self._more.wait()

    async def _works(self, token: str) -> bool:
        path = await self._program()
        if path is None:
            return False
        with tempfile.TemporaryDirectory(prefix="claude-try-") as folder:
            process = await asyncio.create_subprocess_exec(
                str(path),
                "-p",
                "Say OK.",
                "--model",
                TRY_MODEL,
                "--tools",
                "",
                "--no-session-persistence",
                "--output-format",
                "json",
                stdin=asyncio.subprocess.DEVNULL,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
                env=_environment(folder) | {"CLAUDE_CODE_OAUTH_TOKEN": token},
                cwd=folder,
            )
            try:
                out, _ = await asyncio.wait_for(process.communicate(), TRY_SECONDS)
                return json.loads(out).get("is_error") is False
            except (TimeoutError, ValueError, AttributeError):
                return False
            finally:
                if process.returncode is None:
                    with contextlib.suppress(ProcessLookupError):
                        process.kill()
                    await process.wait()

    def _stop(self) -> None:
        if self._expiry is not None:
            self._expiry.cancel()
            self._expiry = None
        process, self._process = self._process, None
        if process is not None and process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                process.kill()
        if self._terminal >= 0:
            asyncio.get_running_loop().remove_reader(self._terminal)
            os.close(self._terminal)
            self._terminal = -1
        self._said = b""
        if self._folder:
            shutil.rmtree(self._folder, ignore_errors=True)
            self._folder = ""
