"""An interactive terminal in a session's folder, from the app (docs/hub-api.md §8.22, feature
``sessions_terminal``): a pseudo-terminal the computer's runner owns, streamed through the hub.

Nothing opens a port on the computer. The runner asks the hub for work as it always does: a
terminal the app asked for comes back in its poll answer, then the runner carries the terminal's
output to the hub and long-polls the keys the app typed.

The guards, all of them checked here and again on the computer:

- **A trusted device only**, one that opened the terminal (the positions' bar of
  ``hub_passkeys``): another device, a browser paired with a code or an expired passkey check
  never reads, types or closes it. The user's confirmation travels with the request.
- **The computer's own switch** (``session_remote.py terminal on``, off by default): the hub
  opens nothing for a runner that did not say ``on`` in its latest poll, and closes every
  terminal of a computer whose runner says ``off``.
- **Nothing is kept.** Output lives in memory, redacted, bounded to its last ``KEEP`` characters;
  what the user types is relayed to the runner and dropped, in no log and no store. A terminal
  that closes (the user's close, the shell's exit, an idle timeout) loses its output at once;
  only its state stays for a short while, so a screen that was open can say what happened.
- **It never outlives its use**: closed when the app stops reading it (``APP_IDLE``) or the
  user stops typing (``INPUT_IDLE``), and a computer holds a few at a time.
"""

from __future__ import annotations

import asyncio
import re
import time
import uuid
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import (
    ROUTE,
    HubError,
    idempotent,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import ONLINE_WITHIN, _runner_row, check_trusted
from lineup_agent.redaction import redact

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

TERMINAL_RUNNER = "1.22"
KEEP = 200_000  # characters of output kept in memory per terminal
MAX_INPUT = 8_192  # characters per input request (a paste is cut by the app)
MAX_OUTPUT = 64_000  # characters per output report of the runner
MIN_SIZE, MAX_COLS, MAX_ROWS = 10, 400, 200
MAX_PER_MACHINE = 3
MAX_TOTAL = 12
OPEN_WAIT = 60.0  # seconds the runner has to take a terminal that is waiting
APP_IDLE = 300.0  # no read from the app that opened it
INPUT_IDLE = 1800.0  # nothing typed
KEPT_CLOSED = 120.0  # how long a closed terminal's state stays
MAX_WAIT = 25
STATES = ("opening", "open", "closed")
SWITCH = ("on", "off")
_SESSION = re.compile(r"[A-Za-z0-9_-]{1,64}")
_ID = re.compile(r"tm_[0-9a-f]{16}")


@dataclass
class Terminal:
    id: str
    machine: str
    session_id: str
    device_id: str
    cols: int
    rows: int
    created: float
    last_read: float
    last_input: float
    state: str = "opening"
    sent: bool = False
    text: str = ""
    start: int = 0  # the offset of text[0] in everything the terminal said
    inbox: list[str] = field(default_factory=list)
    resize: tuple[int, int] | None = None
    closing: bool = False
    exit_code: int | None = None
    detail: str | None = None
    closed_at: float | None = None

    @property
    def end(self) -> int:
        return self.start + len(self.text)


def _clean_detail(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    text = "".join(c for c in value if c.isprintable()).strip()
    return redact(text)[:200] or None


def size_of(body: dict[str, Any]) -> tuple[int, int]:
    cols, rows = body.get("cols", 80), body.get("rows", 24)
    ok = all(type(v) is int for v in (cols, rows))
    if not ok or not (MIN_SIZE <= cols <= MAX_COLS and MIN_SIZE // 2 <= rows <= MAX_ROWS):
        raise invalid(
            "cols", f"cols is {MIN_SIZE} to {MAX_COLS}, rows {MIN_SIZE // 2} to {MAX_ROWS}."
        )
    return cols, rows


class Terminals:
    """Every terminal the hub holds, and each computer's own switch as its last poll said it."""

    def __init__(self, clock: Callable[[], float] = time.monotonic) -> None:
        self.clock = clock
        self.items: dict[str, Terminal] = {}
        self.switches: dict[str, str] = {}

    # --- The switch and the lifetime --------------------------------------------------

    def noted(self, machine: str, switch: Any) -> None:
        if switch not in SWITCH:
            return
        self.switches[machine] = switch
        if switch == "off":
            for item in self.items.values():
                if item.machine == machine and item.state != "closed":
                    self._close(item, "Terminals were turned off on this computer.")

    def _close(self, item: Terminal, detail: str | None, exit_code: int | None = None) -> None:
        """Ends it and drops everything it held: its output, the keys not yet taken."""
        item.state, item.closing = "closed", False
        item.text, item.inbox, item.resize = "", [], None
        item.start = 0
        item.detail = item.detail or detail
        item.exit_code = exit_code if exit_code is not None else item.exit_code
        item.closed_at = self.clock()

    def expire(self) -> None:
        now = self.clock()
        for item in list(self.items.values()):
            if item.state == "closed":
                if now - (item.closed_at or now) > KEPT_CLOSED:
                    del self.items[item.id]
            elif item.state == "opening" and now - item.created > OPEN_WAIT:
                self._close(item, "The computer did not open it.")
            elif now - item.last_read > APP_IDLE:
                self._ask_close(item, "Closed: the app stopped reading it.")
            elif now - item.last_input > INPUT_IDLE:
                self._ask_close(item, "Closed: nothing was typed for a while.")

    def _ask_close(self, item: Terminal, detail: str) -> None:
        """The runner is told to end the shell; an unopened one is simply dropped."""
        item.detail = item.detail or detail
        if item.state == "opening":
            self._close(item, detail)
        else:
            item.closing = True

    # --- The app's side ----------------------------------------------------------------

    def open(self, machine: str, session_id: str, device_id: str, cols: int, rows: int) -> Terminal:
        self.expire()
        live = [i for i in self.items.values() if i.state != "closed"]
        if len(live) >= MAX_TOTAL or sum(i.machine == machine for i in live) >= MAX_PER_MACHINE:
            raise HubError(429, "too_many_terminals", "Close a terminal first: too many are open.")
        now = self.clock()
        item = Terminal(
            id="tm_" + uuid.uuid4().hex[:16],
            machine=machine,
            session_id=session_id,
            device_id=device_id,
            cols=cols,
            rows=rows,
            created=now,
            last_read=now,
            last_input=now,
        )
        self.items[item.id] = item
        return item

    def mine(self, terminal_id: str, device_id: str) -> Terminal:
        self.expire()
        item = self.items.get(terminal_id)
        if item is None or item.device_id != device_id:
            raise not_found("No such terminal.")
        return item

    def listed(self, device_id: str, session_id: str | None) -> list[Terminal]:
        self.expire()
        return [
            i
            for i in self.items.values()
            if i.device_id == device_id
            and i.state != "closed"
            and (session_id is None or i.session_id == session_id)
        ]

    def typed(self, item: Terminal, data: str) -> None:
        if item.state == "closed":
            raise HubError(409, "terminal_closed", "This terminal is closed.")
        item.inbox.append(data)
        item.last_input = item.last_read = self.clock()

    def resized(self, item: Terminal, cols: int, rows: int) -> None:
        if item.state == "closed":
            raise HubError(409, "terminal_closed", "This terminal is closed.")
        item.cols, item.rows, item.resize = cols, rows, (cols, rows)
        item.last_read = self.clock()

    def closed_by_user(self, item: Terminal) -> None:
        if item.state != "closed":
            self._ask_close(item, "Closed from the app.")

    def read(self, item: Terminal, after: int) -> dict[str, Any]:
        """What the terminal said from offset ``after`` on. An offset the kept output no longer
        reaches (or one past its end, after a restart) starts again at what is kept."""
        item.last_read = self.clock()
        reset = after < item.start or after > item.end
        begin = item.start if reset else after
        return {
            "terminal": self.view(item),
            "data": item.text[begin - item.start :],
            "offset": item.end,
            "reset": reset and after != 0,
        }

    def ready(self, item: Terminal, after: int) -> bool:
        """Whether a read from ``after`` has something to say."""
        return item.state == "closed" or item.end != after or item.closing

    @staticmethod
    def view(item: Terminal) -> dict[str, Any]:
        return {
            "id": item.id,
            "machine": item.machine,
            "session_id": item.session_id,
            "state": item.state,
            "cols": item.cols,
            "rows": item.rows,
            "exit_code": item.exit_code,
            "detail": item.detail,
        }

    # --- The runner's side -------------------------------------------------------------

    def for_runner(self, machine: str) -> list[dict[str, Any]]:
        """The terminals waiting for this computer, each handed over once."""
        self.expire()
        taken = []
        for item in self.items.values():
            if item.machine == machine and item.state == "opening" and not item.sent:
                item.sent = True
                taken.append(
                    {
                        "id": item.id,
                        "session_id": item.session_id,
                        "cols": item.cols,
                        "rows": item.rows,
                    }
                )
        return taken

    def runner_item(self, machine: str, terminal_id: str) -> Terminal:
        self.expire()
        item = self.items.get(terminal_id)
        if item is None or item.machine != machine:
            raise not_found("No such terminal.")
        return item

    def output(
        self,
        item: Terminal,
        data: str,
        opened: bool,
        exit_code: int | None,
        ended: bool,
        detail: str | None,
    ) -> dict[str, Any]:
        """What the runner saw: redacted again here, kept bounded, dropped once closed."""
        if item.state == "closed":
            return {"close": True}
        if opened and item.state == "opening":
            item.state = "open"
        if data:
            total = item.end + len(clean := redact(data))
            item.text = (item.text + clean)[-KEEP:]
            item.start = total - len(item.text)
        if ended:
            self._close(item, detail, exit_code)
            return {"close": True}
        if detail and item.detail is None:
            item.detail = detail
        return {"close": item.closing}

    def for_runner_input(self, item: Terminal) -> dict[str, Any]:
        """The keys typed and the size asked since its last call; ``close`` once it must end."""
        keys, item.inbox = "".join(item.inbox), []
        size, item.resize = item.resize, None
        return {
            "input": keys,
            "resize": {"cols": size[0], "rows": size[1]} if size else None,
            "close": item.closing or item.state == "closed",
        }

    def input_waits(self, item: Terminal) -> bool:
        return bool(item.inbox) or item.resize is not None or item.closing or item.state == "closed"


def state_of(request: Request) -> Terminals:
    found: Terminals | None = getattr(request.app.state, "hub_terminals", None)
    if found is None:
        found = Terminals()
        request.app.state.hub_terminals = found
    return found


def switch_view(request: Request, machine: str | None) -> str | None:
    """A computer's own switch as its runner last said it: ``on``, ``off`` or None."""
    return state_of(request).switches.get(machine) if machine else None


def _owner(request: Request, session_id: str) -> str | None:
    store = session_store(request)
    with store.lock:
        row = store.db.execute(
            "SELECT machine FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
    return row["machine"] if row else None


def _wait(request: Request) -> int:
    value = request.query_params.get("wait", "0")
    if not value.isdigit() or int(value) > MAX_WAIT:
        raise invalid("wait", f"wait is 0 to {MAX_WAIT} seconds.")
    return int(value)


def _after(request: Request) -> int:
    value = request.query_params.get("after", "0")
    if not value.isdigit() or len(value) > 12:
        raise invalid("after", "after is the offset the app has read so far.")
    return int(value)


@router.post("/sessions/remote/terminals")
async def open_terminal(request: Request, device: AppDevice) -> Response:
    """Opens a terminal in the session's folder on its computer. A trusted device only, after the
    user confirmed, and only for a computer whose own switch is on."""
    check_trusted(request, device)
    body = await read_json(request)
    session_id = body.get("session_id")
    if not isinstance(session_id, str) or not _SESSION.fullmatch(session_id):
        raise invalid("session_id", "session_id is the session's id.")
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user chose to open a terminal.")
    cols, rows = size_of(body)
    machine = await run_in_threadpool(_owner, request, session_id)
    if machine is None:
        raise not_found("No such session.")
    held = state_of(request)
    if held.switches.get(machine) != "on":
        raise HubError(
            409,
            "terminal_off",
            f"Terminals are off on {machine}: run session_remote.py terminal on there.",
        )
    row = await run_in_threadpool(_runner_row, request, machine)
    if row is None or not row["last_poll_at"] or row["last_poll_at"] < _iso_ago(ONLINE_WITHIN):
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    if row["runner_version"] and is_older(row["runner_version"], TERMINAL_RUNNER):
        raise HubError(
            409, "runner_too_old", f"The runner of {machine} is too old: update it for terminals."
        )

    async def create() -> tuple[int, Any]:
        item = held.open(machine, session_id, device.id, cols, rows)
        return 201, {"terminal": held.view(item)}

    return await idempotent(request, "sessions.terminals", create, body)


def _iso_ago(span: timedelta) -> str:
    return iso(datetime.now(UTC) - span)


@router.get("/sessions/remote/terminals")
async def list_terminals(request: Request, device: AppDevice) -> Response:
    """The terminals this device opened and that are still open, to pick one up again."""
    check_trusted(request, device)
    session_id = request.query_params.get("session_id")
    if session_id is not None and not _SESSION.fullmatch(session_id):
        raise invalid("session_id", "session_id is the session's id.")
    held = state_of(request)
    return respond(
        request, {"terminals": [held.view(i) for i in held.listed(device.id, session_id)]}
    )


@router.get("/sessions/remote/terminals/{terminal_id}")
async def read_terminal(terminal_id: str, request: Request, device: AppDevice) -> Response:
    """What the terminal said from offset ``after`` on, after ``wait`` seconds at most with
    nothing new. The output was redacted on the computer and here."""
    check_trusted(request, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    after, wait = _after(request), _wait(request)
    held = state_of(request)
    item = held.mine(terminal_id, device.id)
    loop = asyncio.get_running_loop()
    deadline = loop.time() + wait
    while not held.ready(item, after) and loop.time() < deadline:
        if await request.is_disconnected():
            break
        await asyncio.sleep(0.05)
        item.last_read = held.clock()
    return respond(request, held.read(item, after))


@router.post("/sessions/remote/terminals/{terminal_id}/input")
async def type_in_terminal(terminal_id: str, request: Request, device: AppDevice) -> Response:
    """Keys the user typed, relayed to the shell and kept nowhere."""
    check_trusted(request, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    body = await read_json(request, 64 * 1024)
    data = body.get("data")
    if not isinstance(data, str) or not data or len(data) > MAX_INPUT:
        raise invalid("data", f"data is the keys typed, 1 to {MAX_INPUT} characters.")
    held = state_of(request)
    held.typed(held.mine(terminal_id, device.id), data)
    return respond(request, {"kept": False})


@router.post("/sessions/remote/terminals/{terminal_id}/resize")
async def resize_terminal(terminal_id: str, request: Request, device: AppDevice) -> Response:
    check_trusted(request, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    cols, rows = size_of(await read_json(request))
    held = state_of(request)
    held.resized(held.mine(terminal_id, device.id), cols, rows)
    return respond(request, {"kept": True})


@router.post("/sessions/remote/terminals/{terminal_id}/close")
async def close_terminal(terminal_id: str, request: Request, device: AppDevice) -> Response:
    """Ends the shell and drops what the terminal showed."""
    check_trusted(request, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    held = state_of(request)
    item = held.mine(terminal_id, device.id)
    held.closed_by_user(item)
    return respond(request, {"terminal": held.view(item)})


def _runner_machine(body: dict[str, Any], device: Device) -> str:
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    return device.machine


@router.post("/sessions/remote/runner/terminals/{terminal_id}/output")
async def runner_output(terminal_id: str, request: Request, device: RunnerDevice) -> Response:
    """What the shell printed (already redacted on the computer), or that it ended."""
    body = await read_json(request, 256 * 1024)
    machine = _runner_machine(body, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    data = body.get("data", "")
    code = body.get("exit")
    if not isinstance(data, str) or len(data) > MAX_OUTPUT:
        raise invalid("data", f"data is the output, at most {MAX_OUTPUT} characters.")
    if code is not None and (type(code) is not int or not -1000 <= code <= 1000):
        raise invalid("exit", "exit is the shell's exit code.")
    held = state_of(request)
    item = held.runner_item(machine, terminal_id)
    if held.switches.get(machine) != "on":
        held.noted(machine, "off")
    answer = held.output(
        item,
        data,
        body.get("opened") is True,
        code,
        body.get("ended") is True,
        _clean_detail(body.get("detail")),
    )
    return respond(request, answer)


@router.post("/sessions/remote/runner/terminals/{terminal_id}/input")
async def runner_input(terminal_id: str, request: Request, device: RunnerDevice) -> Response:
    """Long-polls the keys typed since the last call, a new size, and the order to close."""
    body = await read_json(request)
    machine = _runner_machine(body, device)
    if not _ID.fullmatch(terminal_id):
        raise not_found("No such terminal.")
    wait = body.get("wait", 0)
    if type(wait) is not int or not 0 <= wait <= MAX_WAIT:
        raise invalid("wait", f"wait is 0 to {MAX_WAIT} seconds.")
    held = state_of(request)
    item = held.runner_item(machine, terminal_id)
    loop = asyncio.get_running_loop()
    deadline = loop.time() + wait
    while not held.input_waits(item) and loop.time() < deadline:
        if await request.is_disconnected():
            break
        await asyncio.sleep(0.05)
        held.expire()
    return respond(request, held.for_runner_input(item))
