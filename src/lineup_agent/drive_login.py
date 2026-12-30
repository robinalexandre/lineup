"""An iCloud Drive's login redone from the chat, on the one-time page of the iCloud apps
(icloud_web.AppleLogin), docs/drives.md.

The login lives in rclone's config, in the sidecar: this drives rclone's own login over its
API (``config/update``), where rclone asks its questions back instead of at a terminal. The
password goes from the user's browser to the agent, to rclone, to Apple; rclone keeps it in
its config, obscured, as it does after a login by hand: it logs in with it again by itself
during the 30 days. The agent keeps the question rclone asked, never the password.
"""

from __future__ import annotations

import csv
import logging
import re
import time
from collections.abc import Callable
from typing import Any

from lineup_agent.icloud_web import AppleLogin
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.drives import (
    TWO_FACTOR,
    RcloneDrive,
    RcloneRefused,
    drives_listed,
    pick_drive,
)

log = logging.getLogger(__name__)

ICLOUD_TYPE = "iclouddrive"
# Wrappers around wrappers followed to the iCloud remote behind a drive.
MAX_WRAPPERS = 5
# What rclone asks after the password: the code of the user's devices, or which phone number
# gets a text message, when the account has no device and several numbers.
CODE_STATE = "2fa_do"
PHONE_CHOICE_STATE = "2fa_sms_select"
_PASSWORD_REFUSED = re.compile(r"incorrect username or password|sign in failed: 401")
_CODE_REFUSED = "validate2FACode failed"

BY_HAND = "docs/drives.md, password and code, has the login by hand on the server"


def remotes_behind(config: dict[str, Any]) -> list[str]:
    """The remotes a wrapper (alias, crypt, combine, union...) is made of, by name."""
    parts = [str(config.get("remote") or "")]
    for row in csv.reader([str(config.get("upstreams") or "")], delimiter=" "):
        # combine names each part (Documents=icloud:Documents), union doesn't.
        parts += [part.partition("=")[2] or part for part in row]
    return [name for part in parts if (name := part.partition(":")[0]) and ":" in part]


class DriveLogin(AppleLogin):
    """The login of one iCloud Drive. What waits for the code is the state rclone asked it
    in; the rest of the login is in rclone's config meanwhile."""

    PAGE_INTRO = "icloud_drive_page_intro"
    TOOL = "icloud_drive_login"

    def __init__(
        self,
        drive: RcloneDrive,
        public_url: str,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        super().__init__(public_url, clock)
        self.drive = drive
        # The iCloud remote of rclone's config and its Apple ID, read before each link.
        self._remote = ""
        self._apple_id = ""
        drive.chat_login = True

    @property
    def apple_id(self) -> str:
        return self._apple_id

    async def new_link(self) -> str:
        """A link, once rclone said which account it logs in: the page shows it."""
        names, seen = [self.drive.remote.partition(":")[0]], set[str]()
        while names and len(seen) < MAX_WRAPPERS:
            name = names.pop(0)
            if name in seen:
                continue
            seen.add(name)
            try:
                config = await self.drive.configure("config/get", {"name": name})
            except RcloneRefused:
                raise ToolError(f"{self.drive.label}: rclone did not give its config.") from None
            if config.get("type") == ICLOUD_TYPE and config.get("apple_id"):
                self._remote, self._apple_id = name, str(config["apple_id"])
                return self.link()
            names += remotes_behind(config)
        raise ToolError(
            f"{self.drive.label}: rclone's config has no iCloud Drive login behind "
            f"{self.drive.remote} yet. The first one is made by hand: {BY_HAND}."
        )

    async def _step(self, parameters: dict[str, str], **opt: Any) -> dict[str, Any]:
        return await self.drive.configure(
            "config/update",
            {
                "name": self._remote,
                "parameters": parameters,
                "opt": {"nonInteractive": True, **opt},
            },
        )

    async def _sign_in(self, password: str) -> tuple[Any, bool]:
        try:
            # obscure: the password is plain, even one that looks like rclone's obscured ones.
            asked = await self._step({"password": password}, obscure=True)
        except RcloneRefused as exc:
            if _PASSWORD_REFUSED.search(str(exc)):
                raise ToolError("Apple refused the password.") from None
            raise ToolError(
                "rclone could not log in to iCloud Drive: the sidecar's log says why."
            ) from None
        state = asked.get("State") or ""
        if state == PHONE_CHOICE_STATE:
            raise ToolError(
                "This Apple ID has no trusted device and several phone numbers: the number is "
                f"chosen in a terminal. {BY_HAND}."
            )
        return state, bool(state)

    async def _take_code(self, waiting: Any, code: str) -> bool:
        try:
            left = await self._step({}, **{"continue": True, "state": waiting, "result": code})
        except RcloneRefused as exc:
            # A code of the devices can be typed again; after a text message's, rclone has
            # dropped the login.
            if waiting == CODE_STATE and _CODE_REFUSED in str(exc):
                return False
            raise ToolError("Apple did not take the code: the login must start again.") from None
        if left.get("State"):
            raise ToolError("rclone did not finish the login: it must start again.")
        return True

    async def _connected(self, waiting: Any) -> None:
        if self._remote != self.drive.remote.partition(":")[0]:
            # rclone opens the remote it logged in anew, not the wrappers around it.
            try:
                await self.drive.configure("fscache/clear", {})
            except RcloneRefused:
                log.warning("Drive %s: rclone kept its open remotes", self.drive.name)
        log.info("Drive %s: logged in again from the chat", self.drive.name)

    async def finish(self, code: str) -> dict[str, Any]:
        code = "".join(code.split())
        if not (code.isascii() and code.isdigit()):
            raise ToolError("The code is the 6 digits shown on the user's devices.")
        done = await super().finish(code)
        try:
            # The iCloud remote itself: a combine lists its own root without opening it.
            await self.drive.configure("operations/list", {"fs": f"{self._remote}:", "remote": ""})
        except RcloneRefused:
            raise ToolError(
                f"Apple took the login, but {self.drive.label} still does not open. Advanced "
                "Data Protection must be off and access to iCloud data on the web on "
                "(docs/drives.md); the sidecar's log has rclone's answer."
            ) from None
        return {**done, "drive": self.drive.name}


def build_drive_logins(drives: list[RcloneDrive], public_url: str) -> list[DriveLogin]:
    """One per iCloud Drive: the other services log in another way (docs/drives.md)."""
    return [
        DriveLogin(drive, public_url)
        for drive in drives
        if drive.backend is not None and drive.backend.login == TWO_FACTOR
    ]


def build_drive_login_tools(logins: list[DriveLogin]) -> list[Tool]:
    """The tool for the iCloud Drives; ``[]`` without any."""
    if not logins:
        return []
    drives = [login.drive for login in logins]

    def pick(args: dict[str, Any], code: str) -> DriveLogin:
        waiting = [login for login in logins if login.code_waiting]
        if code and not args.get("drive") and len(waiting) == 1:
            return waiting[0]
        drive = pick_drive(drives, args.get("drive"))
        return next(login for login in logins if login.drive is drive)

    async def icloud_drive_login(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        if ctx.scheduled and not ctx.approved_plan:
            raise ToolError("An iCloud login needs the user at their phone: not from a task.")
        code = str(args.get("code") or "").strip()
        login = pick(args, code)
        if code:
            return await login.finish(code)
        return {
            "link": await login.new_link(),
            "note": (
                "Valid 10 minutes, once. The user opens it and types their Apple ID password "
                "there, never in the chat; Apple then shows a 6-digit code on their devices, "
                "which they give you: call icloud_drive_login again with it."
            ),
        }

    return [
        Tool(
            name="icloud_drive_login",
            description=(
                "Log in to iCloud Drive again from the chat, when a drive tool says its login "
                "was refused and the user asks for it. Only iCloud Drive's files: Reminders, "
                "Notes and Find My have a login of their own. Without code: a one-time link "
                "where the user types their Apple ID password themselves; give it as is, in "
                "writing, and never ask for the password in the chat. Then call again with "
                "code, the 6-digit code their devices show: the drive works again at once."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "drive": {
                        "type": "string",
                        "description": f"Which drive, when there are several: "
                        f"{drives_listed(drives)}.",
                    },
                    "code": {
                        "type": "string",
                        "description": "The 6-digit code shown on the user's devices, once "
                        "they typed the password on the link's page.",
                    },
                },
            },
            handler=icloud_drive_login,
            secret_args=frozenset({"code"}),
        )
    ]
