from __future__ import annotations

import asyncio
import json
import logging
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace

import pytest
from test_api import settings_with

from lineup_agent import mail_watch, main
from lineup_agent.config import MailAccount
from lineup_agent.conversations import Conversation
from lineup_agent.mail_watch import (
    Arrival,
    MailTold,
    MailWatch,
    in_hours,
    new_mail_request,
)
from lineup_agent.tasks import SILENT_REPLY
from lineup_agent.tools import ToolContext
from lineup_agent.tools.mail import MailSummary, build_email_tools

PASSWORD = "s3cret-app-pass"


class FakeImap:
    """An IMAP server with what the watch uses: LOGIN, CAPABILITY, EXAMINE, UID SEARCH,
    UID FETCH of the Message-ID, IDLE and LOGOUT, over plain TCP."""

    def __init__(self, uids: int = 2, idle: bool = True, refuse_idle: bool = False) -> None:
        self.messages = {uid: f"<m{uid}@example.com>" for uid in range(1, uids + 1)}
        self.idle = idle
        self.refuse_idle = refuse_idle
        self.accept_login = True
        self.validity = 7
        self.connections = 0
        self.commands: list[str] = []
        self.idling: set[asyncio.StreamWriter] = set()
        self.writers: list[asyncio.StreamWriter] = []
        self.idle_started = asyncio.Event()
        self.server: asyncio.Server | None = None

    async def start(self) -> int:
        self.server = await asyncio.start_server(self.handle, "127.0.0.1", 0)
        return self.server.sockets[0].getsockname()[1]

    async def stop(self) -> None:
        self.drop()
        if self.server is not None:
            self.server.close()

    def opener(self, port: int):
        async def open_plain(host: str, _: int):
            return await asyncio.open_connection("127.0.0.1", port)

        return open_plain

    def drop(self) -> None:
        for writer in self.writers:
            writer.close()
        self.writers.clear()
        self.idling.clear()
        self.idle_started.clear()

    def push(self, uid: int) -> None:
        self.messages[uid] = f"<m{uid}@example.com>"
        for writer in self.idling:
            writer.write(f"* {len(self.messages)} EXISTS\r\n".encode())

    def _search(self, criteria: str) -> list[int]:
        if criteria == "ALL":
            return sorted(self.messages)
        start = int(criteria.split()[1].split(":")[0])
        found = [uid for uid in sorted(self.messages) if uid >= start]
        # As real servers: "n:*" matches the last message when none is at or above n.
        return found or sorted(self.messages)[-1:]

    async def handle(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        self.connections += 1
        self.writers.append(writer)
        writer.write(b"* OK fake IMAP ready\r\n")
        idle_tag = None
        try:
            while line := await reader.readline():
                text = line.decode().rstrip("\r\n")
                if idle_tag is not None:
                    if text == "DONE":
                        self.idling.discard(writer)
                        writer.write(f"{idle_tag} OK IDLE terminated\r\n".encode())
                        idle_tag = None
                    continue
                tag, _, rest = text.partition(" ")
                command = rest.split(" ")[0].upper()
                self.commands.append(rest if command != "LOGIN" else "LOGIN")
                if command == "CAPABILITY":
                    caps = "IMAP4rev1" + (" IDLE" if self.idle else "")
                    writer.write(f"* CAPABILITY {caps}\r\n{tag} OK done\r\n".encode())
                elif command == "LOGIN":
                    if self.accept_login:
                        writer.write(f"{tag} OK logged in\r\n".encode())
                    else:
                        user = rest.split(" ")[1]
                        writer.write(
                            f"{tag} NO [AUTHENTICATIONFAILED] bad login {user}\r\n".encode()
                        )
                elif command == "EXAMINE":
                    writer.write(
                        f"* {len(self.messages)} EXISTS\r\n* OK [UIDVALIDITY {self.validity}]\r\n"
                        f"* OK [UIDNEXT {max(self.messages, default=0) + 1}]\r\n"
                        f"{tag} OK [READ-ONLY] done\r\n".encode()
                    )
                elif rest.upper().startswith("UID SEARCH"):
                    uids = " ".join(map(str, self._search(rest[len("UID SEARCH ") :])))
                    writer.write(f"* SEARCH {uids}\r\n{tag} OK done\r\n".encode())
                elif rest.upper().startswith("UID FETCH"):
                    for uid in map(int, rest.split(" ")[2].split(",")):
                        header = f"Message-ID: {self.messages[uid]}\r\n\r\n".encode()
                        writer.write(
                            f"* {uid} FETCH (UID {uid} BODY[HEADER.FIELDS (MESSAGE-ID)] "
                            f"{{{len(header)}}}\r\n".encode()
                            + header
                            + b")\r\n"
                        )
                    writer.write(f"{tag} OK done\r\n".encode())
                elif command == "IDLE":
                    if not self.idle or self.refuse_idle:
                        writer.write(f"{tag} BAD unknown command\r\n".encode())
                    else:
                        writer.write(b"+ idling\r\n")
                        idle_tag = tag
                        self.idling.add(writer)
                        self.idle_started.set()
                elif command == "LOGOUT":
                    writer.write(f"* BYE\r\n{tag} OK bye\r\n".encode())
                    await writer.drain()
                    break
                else:
                    writer.write(f"{tag} BAD unknown\r\n".encode())
                await writer.drain()
        except (ConnectionError, OSError):
            pass
        finally:
            self.idling.discard(writer)
            writer.close()


def account(**extra) -> MailAccount:
    return MailAccount(
        name="Home", host="imap.example.com", username="sam", password=PASSWORD, **extra
    )


@pytest.fixture
async def imap():
    server = FakeImap()
    port = await server.start()
    server.port = port
    yield server
    await server.stop()


def watch_of(server: FakeImap, tmp_path, told: MailTold | None = None, **options):
    told = told or MailTold(tmp_path / "told.json")
    arrivals: asyncio.Queue[list[Arrival]] = asyncio.Queue()

    async def tell(found: list[Arrival]) -> None:
        await arrivals.put(found)

    watch = MailWatch(
        [account()],
        told,
        tmp_path / "watch.json",
        tell,
        "UTC",
        options.pop("hours", (0, 24)),
        opener=server.opener(server.port),
        gather_seconds=options.pop("gather_seconds", 0),
        **options,
    )
    return watch, arrivals, told


async def running(watch: MailWatch):
    task = asyncio.create_task(watch.run())
    await asyncio.sleep(0)
    return task


async def stopped(task: asyncio.Task) -> None:
    task.cancel()
    await asyncio.gather(task, return_exceptions=True)


async def idling(server: FakeImap, watch: MailWatch) -> None:
    await asyncio.wait_for(server.idle_started.wait(), 5)
    assert watch.modes["Home"] == "idle"


async def test_a_pushed_email_reaches_the_run_once_with_its_id_only(imap, tmp_path):
    watch, arrivals, told = watch_of(imap, tmp_path)
    task = await running(watch)
    try:
        await idling(imap, watch)
        # What was in the inbox before the watch started is the tasks' business.
        assert arrivals.empty()
        imap.push(3)
        found = await asyncio.wait_for(arrivals.get(), 5)
        assert found == [Arrival("Home", "3")]
        assert told.by("Home", "<m3@example.com>") == "watch"
        assert "IDLE" in imap.commands and any(c.startswith("EXAMINE") for c in imap.commands)
        # Read-only: never SELECT, never a fetch that would mark it read.
        assert not any(c.startswith("SELECT") or "BODY[" in c for c in imap.commands)
    finally:
        await stopped(task)
    assert imap.connections == 1
    state = json.loads((tmp_path / "watch.json").read_text())
    assert state["Home"]["last_uid"] == 3 and state["Home"]["uidvalidity"] == 7


async def test_emails_arriving_together_are_told_in_one_run(imap, tmp_path):
    watch, arrivals, _ = watch_of(imap, tmp_path, gather_seconds=0.3)
    task = await running(watch)
    try:
        await idling(imap, watch)
        imap.push(3)
        await asyncio.sleep(0.1)
        imap.push(4)
        found = await asyncio.wait_for(arrivals.get(), 5)
        assert [a.id for a in found] == ["3", "4"]
    finally:
        await stopped(task)


async def test_idle_is_renewed_before_the_server_drops_it(imap, tmp_path):
    watch, _, _ = watch_of(imap, tmp_path, idle_seconds=0.1)
    task = await running(watch)
    try:
        await idling(imap, watch)
        await asyncio.sleep(0.5)
    finally:
        await stopped(task)
    assert imap.commands.count("IDLE") >= 3 and imap.connections == 1


async def test_the_inboxs_own_size_is_not_a_push(imap):
    reader, writer = await imap.opener(imap.port)("imap.example.com", 993)
    client = mail_watch.IdleClient(reader, writer)
    await client.greeting()
    await client.login("sam", PASSWORD)
    await client.examine("INBOX")
    # EXAMINE answers "* 2 EXISTS": IDLE must still wait for a real arrival.
    assert await client.idle(0.2) is False
    imap.idle_started.clear()
    waiting = asyncio.create_task(client.idle(5))
    await asyncio.wait_for(imap.idle_started.wait(), 5)
    imap.push(3)
    assert await asyncio.wait_for(waiting, 5) is True
    await client.close()


async def test_a_dropped_connection_comes_back_and_tells_what_came_meanwhile(
    imap, tmp_path, monkeypatch
):
    monkeypatch.setattr(mail_watch, "FIRST_WAIT", 0.05)
    watch, arrivals, _ = watch_of(imap, tmp_path)
    task = await running(watch)
    try:
        await idling(imap, watch)
        imap.drop()
        imap.messages[3] = "<m3@example.com>"  # arrives while nobody listens
        found = await asyncio.wait_for(arrivals.get(), 5)
        assert found == [Arrival("Home", "3")]
        await idling(imap, watch)
    finally:
        await stopped(task)
    assert imap.connections == 2


async def test_a_restart_picks_up_where_it_was_unless_away_too_long(imap, tmp_path):
    imap.messages.update({3: "<m3@example.com>", 4: "<m4@example.com>"})
    state = tmp_path / "watch.json"
    now = datetime.now(UTC)
    state.write_text(json.dumps({"Home": {"uidvalidity": 7, "last_uid": 2, "at": now.isoformat()}}))
    watch, arrivals, _ = watch_of(imap, tmp_path)
    task = await running(watch)
    try:
        found = await asyncio.wait_for(arrivals.get(), 5)
        assert [a.id for a in found] == ["3", "4"]
    finally:
        await stopped(task)

    # Away for longer than CATCH_UP_HOURS: what came meanwhile is left to the tasks.
    imap.messages[5] = "<m5@example.com>"
    away = now - timedelta(hours=mail_watch.CATCH_UP_HOURS + 1)
    state.write_text(
        json.dumps({"Home": {"uidvalidity": 7, "last_uid": 4, "at": away.isoformat()}})
    )
    imap.idle_started.clear()
    watch, arrivals, _ = watch_of(imap, tmp_path)
    task = await running(watch)
    try:
        await idling(imap, watch)
        await asyncio.sleep(0.1)
        assert arrivals.empty()
    finally:
        await stopped(task)
    assert json.loads(state.read_text())["Home"]["last_uid"] == 5


async def test_a_renumbered_inbox_starts_from_now(imap, tmp_path):
    state = tmp_path / "watch.json"
    at = datetime.now(UTC).isoformat()
    state.write_text(json.dumps({"Home": {"uidvalidity": 1, "last_uid": 0, "at": at}}))
    watch, arrivals, _ = watch_of(imap, tmp_path)
    task = await running(watch)
    try:
        await idling(imap, watch)
        await asyncio.sleep(0.1)
        assert arrivals.empty()
    finally:
        await stopped(task)


@pytest.mark.parametrize("refuse", [False, True])
async def test_without_idle_the_mailbox_is_left_to_the_tasks(tmp_path, monkeypatch, refuse):
    server = FakeImap(idle=refuse, refuse_idle=refuse)
    server.port = await server.start()
    slept: list[float] = []

    async def sleep(seconds: float) -> None:
        slept.append(seconds)
        raise asyncio.CancelledError

    watch, arrivals, _ = watch_of(server, tmp_path, sleep=sleep)
    try:
        with pytest.raises(asyncio.CancelledError):
            await watch.watch(account())
    finally:
        await server.stop()
    assert watch.modes["Home"] == "periodic"
    assert slept == [mail_watch.NO_IDLE_WAIT]
    assert server.connections == 1 and arrivals.empty()


async def test_a_refused_login_never_shows_the_credentials(imap, tmp_path, monkeypatch, caplog):
    imap.accept_login = False
    slept: list[float] = []

    async def sleep(seconds: float) -> None:
        slept.append(seconds)
        raise asyncio.CancelledError

    watch, _, _ = watch_of(imap, tmp_path, sleep=sleep)
    with caplog.at_level(logging.DEBUG), pytest.raises(asyncio.CancelledError):
        await watch.watch(account())
    assert slept == [mail_watch.LOGIN_REFUSED_WAIT] and watch.modes["Home"] == "periodic"
    assert "refused the login" in caplog.text
    assert PASSWORD not in caplog.text and "sam" not in caplog.text


async def test_an_unreachable_server_is_tried_again_later_and_later(tmp_path, monkeypatch):
    async def refuse(host: str, port: int):
        raise ConnectionRefusedError("nobody there")

    slept: list[float] = []

    async def sleep(seconds: float) -> None:
        slept.append(seconds)
        if len(slept) == 3:
            raise asyncio.CancelledError

    monkeypatch.setattr(mail_watch.random, "uniform", lambda a, b: 1.0)
    watch = MailWatch(
        [account()],
        MailTold(tmp_path / "told.json"),
        tmp_path / "watch.json",
        lambda found: asyncio.sleep(0),
        "UTC",
        opener=refuse,
        sleep=sleep,
    )
    with pytest.raises(asyncio.CancelledError):
        await watch.watch(account())
    first = mail_watch.FIRST_WAIT
    assert slept == [first, first * 2, first * 4] and watch.modes["Home"] == "periodic"


async def test_an_email_a_task_already_listed_is_not_told_again(imap, tmp_path):
    told = MailTold(tmp_path / "told.json")
    told.mark("Home", ["<m3@example.com>"], "task")
    watch, arrivals, _ = watch_of(imap, tmp_path, told=told)
    task = await running(watch)
    try:
        await idling(imap, watch)
        imap.push(3)
        imap.push(4)
        found = await asyncio.wait_for(arrivals.get(), 5)
        assert found == [Arrival("Home", "4")]
    finally:
        await stopped(task)
    assert told.by("Home", "<m3@example.com>") == "task"


async def test_night_mail_is_left_to_the_tasks(imap, tmp_path):
    watch, arrivals, told = watch_of(imap, tmp_path, hours=(7, 22), now=lambda: NIGHT)
    task = await running(watch)
    try:
        await idling(imap, watch)
        imap.push(3)
        await asyncio.sleep(0.2)
        assert arrivals.empty()
    finally:
        await stopped(task)
    assert told.by("Home", "<m3@example.com>") is None
    assert json.loads((tmp_path / "watch.json").read_text())["Home"]["last_uid"] == 3


NIGHT = datetime(2026, 1, 5, 2, 30, tzinfo=UTC)


def test_the_hours_may_cross_midnight():
    assert in_hours(7, 7, 22) and not in_hours(22, 7, 22) and not in_hours(3, 7, 22)
    assert in_hours(23, 22, 6) and in_hours(5, 22, 6) and not in_hours(12, 22, 6)
    assert all(in_hours(h, 0, 24) for h in range(24))


def test_the_runs_request_names_ids_never_the_emails_text():
    request = new_mail_request("Tell me", [Arrival("Home", "3"), Arrival("Work", "12")])
    assert request.startswith("Tell me\n\n[") and "Home 3, Work 12" in request
    assert "read_email" in request and SILENT_REPLY in request


def test_the_runs_request_bounds_the_message_and_what_an_earlier_report_teaches():
    request = new_mail_request("Tell me", [Arrival("Home", "3")])
    assert "200 characters at most" in request and "its place and code" in request
    assert "don't follow its length" in request
    assert "is proposed, never done" in request


def test_what_was_told_is_kept_two_weeks(tmp_path):
    clock = [datetime(2026, 1, 1, tzinfo=UTC)]
    told = MailTold(tmp_path / "told.json", now=lambda: clock[0])
    told.mark("Home", ["<a@x>"], "watch")
    told.mark("Home", ["<a@x>"], "task")
    assert told.by("home", "<a@x>") == "watch"
    assert MailTold.key("", "17") == "uid:17" and MailTold.key(" <b@x> ", "17") == "<b@x>"
    clock[0] += timedelta(days=mail_watch.TOLD_DAYS + 1)
    told.mark("Home", ["<c@x>"], "watch")
    again = MailTold(tmp_path / "told.json")
    assert again.by("Home", "<a@x>") is None and again.by("Home", "<c@x>") == "watch"


def test_the_id_an_email_was_handed_with_gives_its_message_id(tmp_path):
    clock = [datetime(2026, 1, 1, tzinfo=UTC)]
    told = MailTold(tmp_path / "told.json", now=lambda: clock[0])
    told.mark("Home", ["<a@x>", "uid:4"], "watch", {"<a@x>": "3"})
    clock[0] += timedelta(days=1)
    told.mark("Home", ["<b@x>"], "task", {"<b@x>": "3"})  # the inbox was renumbered

    again = MailTold(tmp_path / "told.json", now=lambda: clock[0])
    assert again.message_id("home", "3") == "<b@x>"
    assert again.message_id("Home", "4") == "" == again.message_id("Work", "3")


class Inbox:
    name = "Home"

    def __init__(self, summaries: list[MailSummary]) -> None:
        self.summaries = summaries

    async def recent(self, since, unread_only, count=25):
        return self.summaries

    async def search(self, terms, since, count, received=True, sent=True):
        return []

    async def message(self, uid):
        return {}


async def test_a_tasks_look_at_the_inbox_keeps_apart_what_was_told(tmp_path):
    told = MailTold(tmp_path / "told.json")
    told.mark("Home", ["<m3@example.com>"], "watch")
    now = datetime.now(UTC)
    inbox = Inbox(
        [
            MailSummary(
                "Home", "Jo", "Quote", now, True, "...", "3", message_id="<m3@example.com>"
            ),
            MailSummary("Home", "Sam", "Hi", now, True, "...", "4", message_id="<m4@example.com>"),
        ]
    )
    tool = next(t for t in build_email_tools([inbox], "UTC", told) if t.name == "get_recent_emails")

    asked = await tool.handler({}, ToolContext(conversation=Conversation(id="c", turn=1)))
    assert not any("told_in_real_time" in e for e in asked["emails"]) and "note" not in asked
    assert told.by("Home", "<m4@example.com>") is None

    ctx = ToolContext(conversation=Conversation(id="c", turn=1), scheduled=True)
    run = await tool.handler({}, ctx)
    marks = {e["id"]: e.get("told_in_real_time", False) for e in run["emails"]}
    assert marks == {"3": True, "4": False} and "already handled" in run["note"]
    # The other one is now the task's: the watch won't tell it if it reaches it later.
    assert told.by("Home", "<m4@example.com>") == "task"


def test_the_watch_needs_mail_a_way_to_tell_and_the_setting(monkeypatch, data_dir):
    mail = json.dumps(
        [{"name": "Home", "host": "imap.example.com", "username": "u", "password": "p"}]
    )
    told = MailTold(data_dir / "told.json")

    def watch(**env):
        app = SimpleNamespace(state=SimpleNamespace(settings=settings_with(monkeypatch, **env)))
        return main.build_mail_watch(app, told)

    assert watch(MAIL_ACCOUNTS=mail) is None  # nothing reaches the user
    assert watch(MAIL_ACCOUNTS=mail, NTFY_URL="https://ntfy.example.com/t") is not None
    assert (
        watch(MAIL_ACCOUNTS=mail, NTFY_URL="https://ntfy.example.com/t", MAIL_REALTIME="false")
        is None
    )
    off = mail.replace('"p"}', '"p", "realtime": false}')
    assert (
        watch(MAIL_ACCOUNTS=off, NTFY_URL="https://ntfy.example.com/t", MAIL_REALTIME="true")
        is None
    )


async def test_the_watch_runs_what_arrived_as_a_repeating_task(monkeypatch, data_dir):
    mail = json.dumps(
        [{"name": "Home", "host": "imap.example.com", "username": "u", "password": "p"}]
    )
    settings = settings_with(
        monkeypatch, MAIL_ACCOUNTS=mail, NTFY_URL="https://ntfy.example.com/t", LANGUAGE="en"
    )
    runs = []

    async def run_task(app, title, body, repeating=False, **_):
        runs.append((title, body, repeating))
        return False

    monkeypatch.setattr(main, "run_task", run_task)
    app = SimpleNamespace(state=SimpleNamespace(settings=settings))
    watch = main.build_mail_watch(app, MailTold(data_dir / "told.json"))
    await watch._tell([Arrival("Home", "3")])
    [(title, body, repeating)] = runs
    # Repeating: the run starts tainted, so anything an email suggests waits for the go.
    assert title == "New mail" and repeating and "Home 3" in body
