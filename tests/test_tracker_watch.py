"""A push when a followed Linear issue changes (tracker_watch.py, docs/hub-api.md §37.1): none
for the first read, for the user's own changes or twice for the same one."""

import copy
import itertools
import json
from datetime import UTC, datetime, timedelta

import httpx
import pytest
import respx
from test_hub_push import TOKEN_A, FakeTransport, register

from lineup_agent.hub_push import PushCenter
from lineup_agent.hub_space import space_of
from lineup_agent.hub_store import HubStore
from lineup_agent.i18n import strings
from lineup_agent.tracker_watch import TrackerWatch
from lineup_agent.trackers import Scope, TrackerStore, linear_issue

NOW = datetime(2026, 12, 1, 9, 0, tzinfo=UTC)
LINEAR = "https://api.linear.app/graphql"
TEAM = "team-1"


def row(ref: str, status: str = "In Progress", kind: str = "started", who: str | None = "sam"):
    return {
        "id": ref,
        "identifier": f"ENG-{ref[-2:]}",
        "title": f"Task {ref}",
        "url": f"https://linear.app/acme/issue/ENG-{ref[-2:]}/task",
        "priority": 2,
        "priorityLabel": "High",
        "updatedAt": "2026-12-01T10:00:00.000Z",
        "state": {"id": f"st-{status}", "name": status, "type": kind},
        "assignee": {"name": who, "displayName": who} if who else None,
        "team": {"id": TEAM, "key": "ENG"},
    }


class Tracker:
    """What Linear answers, changed by the tests."""

    def __init__(self, *rows) -> None:
        self.rows = {r["id"]: r for r in rows}
        self.asked = 0
        self.before_answer = None

    def __call__(self, request: httpx.Request) -> httpx.Response:
        sent = json.loads(request.content)
        self.asked += 1
        if "issues(first" in sent["query"]:
            teams = sent["variables"]["teams"]
            nodes = [
                r
                for r in self.rows.values()
                if r["state"]["type"] != "completed" and r["team"]["id"] in teams
            ]
            if self.before_answer is not None:
                self.before_answer()
            return httpx.Response(200, json={"data": {"issues": {"nodes": nodes}}})
        return httpx.Response(200, json={"data": {"issue": self.rows.get(sent["variables"]["id"])}})

    def move(self, ref: str, status: str, kind: str = "started") -> None:
        self.rows[ref] = {**self.rows[ref], "state": {"id": status, "name": status, "type": kind}}


@pytest.fixture
def hub(tmp_path):
    store = HubStore(tmp_path / "hub.sqlite", now=lambda: NOW)
    yield store
    store.close()


@pytest.fixture
def trackers(tmp_path):
    store = TrackerStore(tmp_path / "trackers")
    store.load()
    account = store.add_account(
        "linear", host="linear.app", email="", login="Sam", token="lin_api_x", write=True
    )
    store.set_followed(account["id"], [Scope(TEAM, "ENG", "Engineering")])
    return store


class Setup:
    def __init__(self, hub, trackers, space=lambda kind, item: "perso", **prefs) -> None:
        self.transport = FakeTransport()
        self.center = PushCenter(hub, self.transport, "UTC", space=space, clock=lambda: NOW)
        register(hub, TOKEN_A, **prefs)
        self.trackers = trackers
        self.ticks = itertools.count()
        self.http = httpx.AsyncClient()
        self.account = trackers.accounts[0]["id"]
        self.watch = self.new_watch()

    def new_watch(self, **options) -> TrackerWatch:
        return TrackerWatch(
            self.trackers,
            self.http,
            lambda: self.center,
            strings("en"),
            clock=lambda: NOW + timedelta(seconds=next(self.ticks)),
            **options,
        )

    async def alerts(self) -> list[dict]:
        await self.center.flush()
        return [
            p.payload
            for p in self.transport.sent
            if p.push_type == "alert" and "alert" in p.payload["aps"]
        ]


@pytest.fixture
async def setup(hub, trackers):
    made = Setup(hub, trackers)
    yield made
    await made.http.aclose()


@respx.mock
async def test_the_first_read_is_no_news_and_a_move_is_one_push(setup):
    linear = Tracker(row("a1"), row("a2"))
    respx.post(LINEAR).mock(side_effect=linear)
    assert await setup.watch.check() == 0
    assert await setup.alerts() == []
    linear.move("a1", "In Review")
    assert await setup.watch.check() == 1
    [alert] = await setup.alerts()
    assert alert["aps"]["alert"] == {
        "title": "ENG-a1",
        "subtitle": "Task a1",
        "body": "Moved to In Review",
    }
    assert alert["hub"]["kind"] == "issue.updated"
    assert alert["hub"]["url"] == "hub://trackers"
    assert await setup.watch.check() == 0


@respx.mock
async def test_a_new_assignee_is_told_and_nothing_else_moves(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    linear.rows["a1"]["assignee"] = {"name": "Alex", "displayName": "alex"}
    assert await setup.watch.check() == 1
    [alert] = await setup.alerts()
    assert alert["aps"]["alert"]["body"] == "Assigned to alex"


@respx.mock
async def test_a_change_made_from_the_app_is_no_news_even_if_the_read_predates_it(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    done = row("a1", "In Review")
    issue = linear_issue(done)
    # The user moves the card while the poll's own read (which shows the old status) is in flight.
    linear.before_answer = lambda: setup.watch.own(setup.account, issue)
    assert await setup.watch.check() == 0
    linear.before_answer = None
    linear.rows["a1"] = done
    assert await setup.watch.check() == 0
    assert await setup.alerts() == []
    # A change by someone else after it is news again.
    linear.move("a1", "Done", "completed")
    assert await setup.watch.check() == 1


@respx.mock
async def test_a_change_made_from_the_app_before_the_read_is_no_news(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    linear.rows["a1"] = row("a1", "In Review")
    setup.watch.own(setup.account, linear_issue(linear.rows["a1"]))
    assert await setup.watch.check() == 0


@respx.mock
async def test_nothing_is_sent_twice_after_a_restart(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    before = copy.deepcopy(setup.watch.seen)
    linear.move("a1", "In Review")
    assert await setup.watch.check() == 1

    again = setup.new_watch()
    again.load()
    assert await again.check() == 0

    # Even a restart that lost what was seen sends nothing the center already told.
    lost = setup.new_watch()
    lost.seen = before
    assert await lost.check() == 0
    assert len(await setup.alerts()) == 1


@respx.mock
async def test_an_issue_that_left_the_list_is_read_once_and_told_when_it_was_closed(setup):
    linear = Tracker(row("a1"), row("a2"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    linear.move("a1", "Done", "completed")
    # a2 went to another team: still open, so no news, and it leaves the followed list.
    linear.rows["a2"] = {**linear.rows["a2"], "team": {"id": "team-2", "key": "OPS"}}
    assert await setup.watch.check() == 1
    [alert] = await setup.alerts()
    assert alert["aps"]["alert"]["body"] == "Moved to Done"
    assert "a1" not in setup.watch.seen[setup.account][TEAM]
    assert "a2" not in setup.watch.seen[setup.account][TEAM]


@respx.mock
async def test_a_paused_account_and_a_scope_followed_again_start_from_a_baseline(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    setup.trackers.update_account(setup.account, paused=True)
    await setup.watch.check()
    assert setup.account not in setup.watch.seen
    linear.move("a1", "In Review")
    setup.trackers.update_account(setup.account, paused=False)
    assert await setup.watch.check() == 0
    linear.move("a1", "Done", "completed")
    assert await setup.watch.check() == 1


@respx.mock
async def test_the_dev_activity_off_reads_nothing_and_forgets(setup):
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    off = setup.new_watch(is_off=lambda: True)
    off.seen = copy.deepcopy(setup.watch.seen)
    asked = linear.asked
    assert await off.check() == 0
    assert linear.asked == asked and off.seen == {}


@respx.mock
async def test_a_flood_is_five_pushes_and_one_summary(setup):
    linear = Tracker(*(row(f"a{n}") for n in range(10, 18)))
    respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    for n in range(10, 18):
        linear.move(f"a{n}", "In Review")
    assert await setup.watch.check() == 5
    bodies = [a["aps"]["alert"]["body"] for a in await setup.alerts()]
    assert bodies.count("Moved to In Review") == 5 and "3 more issues changed" in bodies


@respx.mock
async def test_a_tracker_that_fails_or_refuses_changes_nothing_but_the_accounts_error(setup):
    linear = Tracker(row("a1"))
    route = respx.post(LINEAR).mock(side_effect=linear)
    await setup.watch.check()
    route.mock(return_value=httpx.Response(503))
    assert await setup.watch.check() == 0
    assert setup.watch.seen[setup.account][TEAM].keys() == {"a1"}
    route.mock(return_value=httpx.Response(401, json={}))
    assert await setup.watch.check() == 0
    assert setup.trackers.account(setup.account)["error"] == "token_refused"


@respx.mock
async def test_confidential_work_carries_no_text(hub, trackers):
    made = Setup(
        hub, trackers, space=lambda kind, item: space_of(kind, item, pro_hosts=["linear.app"])
    )
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await made.watch.check()
    linear.move("a1", "In Review")
    assert await made.watch.check() == 1
    [alert] = await made.alerts()
    assert "alert" in alert["aps"] and "Task a1" not in json.dumps(alert)
    assert "In Review" not in json.dumps(alert)
    await made.http.aclose()


@respx.mock
async def test_the_issue_category_decides_who_is_told(hub, trackers):
    made = Setup(hub, trackers, categories={"issue_updated": False})
    linear = Tracker(row("a1"))
    respx.post(LINEAR).mock(side_effect=linear)
    await made.watch.check()
    linear.move("a1", "In Review")
    await made.watch.check()
    assert await made.alerts() == []
    await made.http.aclose()
