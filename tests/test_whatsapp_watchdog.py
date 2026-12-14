"""WhatsApp's session restarted when stuck (whatsapp_watchdog.py), against a fake WAHA:
the restart, the refusals, the backoff and the cap, the reset, and no loop across a server
restart."""

import asyncio
import contextlib
import json
import logging
from datetime import UTC, datetime, timedelta

import httpx
import pytest
import respx

from lineup_agent.whatsapp import Waha, WhatsAppChannel
from lineup_agent.whatsapp_watchdog import SessionWatchdog, engine_connected

URL = "http://waha.test"
SESSION = "iris"
START = datetime(2026, 12, 14, 9, 0, tzinfo=UTC)


class Clock:
    def __init__(self) -> None:
        self.now = START

    def __call__(self) -> datetime:
        return self.now

    def at(self, minutes: float) -> None:
        self.now = START + timedelta(minutes=minutes)


class FakeWaha:
    """WAHA's session routes: a status to read, restarts counted, what a restart leads to."""

    def __init__(self, mock: respx.MockRouter, status="STARTING", connected=False) -> None:
        self.status = status
        self.connected = connected
        self.after_restart: str | None = None
        self.restarts = 0
        self.reads = 0
        mock.get(f"{URL}/api/sessions/{SESSION}").mock(side_effect=self.info)
        mock.post(f"{URL}/api/sessions/{SESSION}/restart").mock(side_effect=self.restart)

    def info(self, request: httpx.Request) -> httpx.Response:
        assert request.headers["X-Api-Key"] == "key"
        self.reads += 1
        engine = {"engine": "GOWS", "gows": {"found": True, "connected": self.connected}}
        return httpx.Response(200, json={"name": SESSION, "status": self.status, "engine": engine})

    def restart(self, request: httpx.Request) -> httpx.Response:
        assert request.headers["X-Api-Key"] == "key"
        self.restarts += 1
        if self.after_restart:
            self.status, self.connected = self.after_restart, self.after_restart == "WORKING"
        return httpx.Response(201, json={"name": SESSION, "status": "STARTING"})


@pytest.fixture
def waha():
    with respx.mock(assert_all_called=False) as mock:
        yield mock


def watchdog(path, clock, **kwargs) -> tuple[SessionWatchdog, list]:
    told: list = []
    dog = SessionWatchdog(
        Waha(httpx.AsyncClient(), URL, "key", SESSION),
        path,
        name=SESSION,
        clock=clock,
        **kwargs,
    )
    dog.listeners.append(told.append)
    return dog, told


def fail_at(dog: SessionWatchdog, clock: Clock, *minutes: float) -> None:
    async def run():
        for minute in minutes:
            clock.at(minute)
            await dog.failed()

    asyncio.run(run())


def work_at(dog: SessionWatchdog, clock: Clock, *minutes: float) -> None:
    async def run():
        for minute in minutes:
            clock.at(minute)
            await dog.worked()

    asyncio.run(run())


def test_the_engine_says_whether_it_is_connected():
    assert engine_connected({"engine": {"engine": "GOWS", "gows": {"connected": False}}}) is False
    assert engine_connected({"engine": {"connected": True}}) is True
    assert engine_connected({"engine": "WEBJS"}) is None
    assert engine_connected({}) is None


def test_a_stuck_session_is_restarted_after_a_few_minutes(waha, tmp_path, caplog):
    fake = FakeWaha(waha)
    clock = Clock()
    dog, told = watchdog(tmp_path / "w.json", clock)
    caplog.set_level(logging.WARNING, logger="lineup_agent.whatsapp_watchdog")
    fail_at(dog, clock, 0, 1, 2, 2.9)
    assert fake.reads == 0 and fake.restarts == 0
    fail_at(dog, clock, 3)
    assert fake.restarts == 1 and told == [] and dog.problem is None
    assert "WhatsApp session iris restarted: status STARTING, engine connected false" in caplog.text
    # One look a minute at most, and the restart needs its few minutes again.
    fail_at(dog, clock, 3.1, 3.5, 4)
    assert fake.reads == 1 and fake.restarts == 1


def test_a_working_connected_session_is_left_alone(waha, tmp_path):
    fake = FakeWaha(waha, status="WORKING", connected=True)
    clock = Clock()
    dog, told = watchdog(tmp_path / "w.json", clock)
    fail_at(dog, clock, 0, 3, 5, 10)
    assert fake.reads >= 1 and fake.restarts == 0 and told == []


def test_working_but_disconnected_is_restarted(waha, tmp_path):
    fake = FakeWaha(waha, status="WORKING", connected=False)
    clock = Clock()
    dog, _ = watchdog(tmp_path / "w.json", clock)
    fail_at(dog, clock, 0, 3)
    assert fake.restarts == 1


@pytest.mark.parametrize("status, state", [("SCAN_QR_CODE", "relink"), ("FAILED", "failed")])
def test_never_restarted_while_it_waits_for_the_user(waha, tmp_path, status, state):
    fake = FakeWaha(waha, status=status)
    clock = Clock()
    dog, told = watchdog(tmp_path / "w.json", clock)
    fail_at(dog, clock, 0, 3, 5, 10, 60)
    assert fake.restarts == 0
    assert dog.problem["state"] == state and dog.problem["status"] == status
    assert dog.problem["since"] == "2026-12-14T09:03:00Z"
    # Told once, however long it lasts.
    assert len(told) == 1


def test_restarts_back_off_and_stop_at_the_daily_cap(waha, tmp_path):
    fake = FakeWaha(waha)
    clock = Clock()
    dog, told = watchdog(tmp_path / "w.json", clock, backoff_minutes=[5, 15], daily_restarts=3)
    fail_at(dog, clock, 0, 3)
    assert fake.restarts == 1
    # The first wait is 5 minutes.
    fail_at(dog, clock, 6, 7, 7.9)
    assert fake.restarts == 1
    fail_at(dog, clock, 8)
    assert fake.restarts == 2
    # Then 15, the last wait repeated.
    fail_at(dog, clock, 12, 18, 22)
    assert fake.restarts == 2
    fail_at(dog, clock, 23)
    assert fake.restarts == 3 and told == []
    # The cap: no more restart, the app is told once that WhatsApp stays down.
    fail_at(dog, clock, 26, 40, 60, 120, 600)
    assert fake.restarts == 3
    assert [p["state"] for p in told] == ["stuck"] and told[0]["restarts"] == 3
    # 24 hours after the first restart, one more is allowed; the problem stays until it works.
    fail_at(dog, clock, 24 * 60 + 4)
    assert fake.restarts == 4 and dog.problem["state"] == "stuck"


def test_a_cap_of_zero_only_tells(waha, tmp_path):
    fake = FakeWaha(waha)
    clock = Clock()
    dog, told = watchdog(tmp_path / "w.json", clock, daily_restarts=0)
    fail_at(dog, clock, 0, 3, 10)
    assert fake.restarts == 0 and [p["state"] for p in told] == ["stuck"]


def test_the_problem_clears_when_whatsapp_works_again(waha, tmp_path):
    FakeWaha(waha, status="SCAN_QR_CODE")
    clock = Clock()
    path = tmp_path / "w.json"
    dog, told = watchdog(path, clock)
    fail_at(dog, clock, 0, 3)
    assert dog.problem is not None
    work_at(dog, clock, 5, 6)
    assert dog.problem is None and told[-1] is None and len(told) == 2
    assert json.loads(path.read_text())["problem"] is None


def test_the_wait_starts_over_once_the_session_worked_for_a_while(waha, tmp_path):
    fake = FakeWaha(waha)
    clock = Clock()
    dog, _ = watchdog(tmp_path / "w.json", clock, backoff_minutes=[5, 15, 60])
    fail_at(dog, clock, 0, 3, 8)
    assert fake.restarts == 2
    # Back for a few minutes only: the next restart still waits 15 minutes.
    work_at(dog, clock, 9, 12)
    fail_at(dog, clock, 13, 16, 20, 22)
    assert fake.restarts == 2
    fail_at(dog, clock, 23)
    assert fake.restarts == 3
    # Back for half an hour: the next incident restarts after the first few minutes.
    work_at(dog, clock, 30, 61)
    fail_at(dog, clock, 62, 65)
    assert fake.restarts == 4


def test_a_server_restart_neither_resets_the_cap_nor_tells_again(waha, tmp_path):
    fake = FakeWaha(waha)
    clock = Clock()
    path = tmp_path / "w.json"
    dog, told = watchdog(path, clock, backoff_minutes=[1], daily_restarts=2)
    fail_at(dog, clock, 0, 3, 6, 9)
    assert fake.restarts == 2 and len(told) == 1
    saved = json.loads(path.read_text())
    assert saved["streak"] == 2 and len(saved["restarts"]) == 2
    # The server starts again (a deploy, or the loop watchdog): same file, same cap.
    again, told_again = watchdog(path, clock, backoff_minutes=[1], daily_restarts=2)
    assert again.problem["state"] == "stuck"
    fail_at(again, clock, 20, 23, 30, 60)
    assert fake.restarts == 2 and told_again == []


def test_one_restart_in_flight_at_a_time(tmp_path):
    class Slow:
        def __init__(self) -> None:
            self.restarts = 0
            self.release = asyncio.Event()

        async def session_info(self):
            return {"status": "STARTING"}

        async def restart_session(self):
            self.restarts += 1
            await self.release.wait()

    clock = Clock()
    slow = Slow()
    dog = SessionWatchdog(slow, tmp_path / "w.json", clock=clock, after_seconds=0)

    async def run():
        first = asyncio.create_task(dog.failed())
        await asyncio.sleep(0)
        clock.at(5)
        await dog.failed()
        slow.release.set()
        await first

    asyncio.run(run())
    assert slow.restarts == 1


def test_the_chat_tells_the_watchdog_of_each_read(waha, tmp_path):
    fake = FakeWaha(waha, status="STARTING")
    fake.after_restart = "WORKING"
    reads = waha.get(url__regex=rf"{URL}/api/{SESSION}/chats/.*/messages").mock(
        side_effect=lambda request: (
            httpx.Response(200, json=[]) if fake.status == "WORKING" else httpx.Response(422)
        )
    )
    http = httpx.AsyncClient()
    waha_client = Waha(http, URL, "key", SESSION)
    dog = SessionWatchdog(waha_client, tmp_path / "w.json", after_seconds=0)
    channel = WhatsAppChannel(waha_client, "15550100@c.us", poll_seconds=0, watchdog=dog)

    async def run():
        loop = asyncio.create_task(channel.run())
        for _ in range(200):
            if fake.restarts and reads.calls.last.response.status_code == 200:
                break
            await asyncio.sleep(0.01)
        loop.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await loop

    asyncio.run(run())
    assert fake.restarts == 1 and dog.problem is None
