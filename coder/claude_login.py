"""The coder's full Claude login, renewed without a terminal (docs/jobs.md).

``claude auth login`` prints an address, waits for the code Claude shows once the user has
signed in there, then writes the login. This drives it over pipes for the agent, which shows
the address and takes the code on a one-time page of its own. The code is only good for the
process that printed the address (PKCE): it is written to that process, never kept or logged.
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
import re
import time

from coder import remote_control

log = logging.getLogger("coder.claude_login")

COMMAND = ["claude", "auth", "login"]
VALID_SECONDS = 600
START_SECONDS = 30
FINISH_SECONDS = 60
_ADDRESS = re.compile(rb"https://[^\s\x00-\x1f\x7f]+(?=\s)")
CODE = re.compile(r"^[!-~]{8,2048}$")


class LoginError(Exception):
    pass


class ClaudeLogin:
    """One sign-in at a time: its address is given again while it waits for its code."""

    def __init__(self) -> None:
        self._process: asyncio.subprocess.Process | None = None
        self._address = ""
        self._until = 0.0
        self._lock = asyncio.Lock()

    async def start(self) -> str:
        async with self._lock:
            if self._waiting():
                return self._address
            await self._stop()
            try:
                process = await asyncio.create_subprocess_exec(
                    *COMMAND,
                    env=remote_control.environment(),
                    stdin=asyncio.subprocess.PIPE,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.STDOUT,
                )
            except OSError as exc:
                raise LoginError("claude could not be started") from exc
            self._process = process
            try:
                self._address = await asyncio.wait_for(self._read_address(process), START_SECONDS)
            except (TimeoutError, LoginError) as exc:
                await self._stop()
                raise LoginError("claude auth login gave no address") from exc
            self._until = time.monotonic() + VALID_SECONDS
            asyncio.get_running_loop().call_later(VALID_SECONDS, _kill, process)
            return self._address

    async def finish(self, code: str) -> bool:
        """Whether Claude took the code. The process ends either way: after a refusal, the
        next start gives a new address."""
        if not CODE.match(code):
            return False
        async with self._lock:
            process = self._process
            if process is None or not self._waiting():
                raise LoginError("no sign-in is waiting for a code")
            try:
                await asyncio.wait_for(process.communicate(code.encode() + b"\n"), FINISH_SECONDS)
            except (TimeoutError, OSError) as exc:
                raise LoginError("claude auth login did not finish") from exc
            finally:
                await self._stop()
            done = process.returncode == 0 and remote_control.login_state()["signed_in"]
            log.info("Claude login %s", "renewed" if done else "refused")
            return done

    def _waiting(self) -> bool:
        process = self._process
        return process is not None and process.returncode is None and time.monotonic() < self._until

    @staticmethod
    async def _read_address(process: asyncio.subprocess.Process) -> str:
        said = b""
        while chunk := await process.stdout.read(4096):
            said += chunk
            if found := _ADDRESS.search(said):
                return found[0].decode()
        raise LoginError("claude auth login ended")

    async def _stop(self) -> None:
        process, self._process = self._process, None
        if process is not None:
            _kill(process)
            await process.wait()


def _kill(process: asyncio.subprocess.Process) -> None:
    if process.returncode is None:
        with contextlib.suppress(ProcessLookupError):
            process.kill()
