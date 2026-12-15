"""Today's one "Needs you" inbox (hub_needs_you.py, docs/hub-api.md §5.1): the sessions'
prompts and the deployments waiting join the overview for an app that asks, what was opened
is read on every device, and the mutes and sounds every device shares."""

import asyncio
import json
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from lineup_agent import hub_needs_you, hub_overview, main
from lineup_agent.config import get_settings
from lineup_agent.hub_deployments import Deployments, Listing
from lineup_agent.hub_push import (
    PUSH_RULES,
    Event,
    Prefs,
    PushCenter,
    PushRules,
    alert_payload,
)
from lineup_agent.hub_store import HubStore
from lineup_agent.i18n import strings
from tests.test_hub_push import FakeTransport, register
from tests.test_hub_sessions_remote import (
    AGENT_TOKEN,
    BASE,
    SID,
    a_session,
    answer,
    ask,
    bearer,
    claim,
    get,
    pair,
    ready,
    send,
)

NOW = datetime(2026, 11, 26, 14, 30, tzinfo=UTC)


@pytest.fixture
def client(monkeypatch, tmp_path):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_SESSIONS", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("TIMEZONE", "Europe/Paris")
    get_settings.cache_clear()
    with TestClient(main.app) as test_client:
        yield test_client
    get_settings.cache_clear()


@pytest.fixture
def app_token(client) -> str:
    return pair(client, "app")


@pytest.fixture
def uploader(client) -> str:
    return pair(client, "uploader", "mac")


@pytest.fixture
def runner(client) -> str:
    return pair(client, "runner", "mac")


def today(client, token, needs_you=True) -> dict:
    params = {"needs_you": "1"} if needs_you else {}
    return get(client, token, "/overview", **params)


def prompt_rows(body: dict) -> list[dict]:
    return [item for item in body["attention"] if item["kind"] == "prompt"]


def raise_prompt(client, app_token, uploader, runner, **prompt) -> dict:
    a_session(client, uploader)
    ready(client, app_token, runner)
    command = send(client, app_token).json()["command"]
    claim(client, runner, command["id"])
    return ask(client, runner, command["id"], **prompt).json()["prompt"]


def test_the_about_route_lists_needs_you(client, app_token):
    assert "needs_you" in get(client, app_token, "/about")["features"]


def test_a_prompt_raised_on_the_mac_shows_on_every_device_until_answered(
    client, app_token, uploader, runner
):
    prompt = raise_prompt(client, app_token, uploader, runner, summary="npm test")
    phone = pair(client, "app")
    for token in (app_token, phone):
        (row,) = prompt_rows(today(client, token))
        assert row == {
            **row,
            "kind": "prompt",
            "id": prompt["id"],
            "title": "Bash: npm test",
            "reason": "prompt",
            "severity": 1,
            "tone": "attention",
            "ref": "widgets · mac",
            "repo": "widgets",
            "machine": "mac",
            "needs_answer": True,
            "session_id": SID,
            "risk": "normal",
            "seen": False,
            "muted": False,
        }
    # An older app does not ask: its Today and counts are what they were.
    older = today(client, app_token, needs_you=False)
    assert prompt_rows(older) == [] and older["counts"]["attention"] == 0
    answer(client, phone, prompt["id"], decision="allow")
    assert prompt_rows(today(client, app_token)) == []


def test_a_question_reads_as_its_first_question(client, app_token, uploader, runner):
    questions = [{"question": "Which database?", "options": [{"label": "Postgres"}]}]
    raise_prompt(client, app_token, uploader, runner, kind="question", questions=questions)
    (row,) = prompt_rows(today(client, app_token))
    assert (row["reason"], row["title"]) == ("question", "Which database?")


def seen(client, token, rows, status=200):
    items = [{"kind": r["kind"], "id": r["id"], "version": r["version"]} for r in rows]
    found = client.post(f"{BASE}/overview/seen", json={"items": items}, headers=bearer(token))
    assert found.status_code == status, found.text
    return found.json()


def test_a_row_opened_on_one_device_is_read_on_all(client, app_token, uploader, runner):
    raise_prompt(client, app_token, uploader, runner, summary="npm test")
    phone = pair(client, "app")
    rows = prompt_rows(today(client, app_token))
    assert today(client, phone)["counts"]["unseen"] == 1
    assert seen(client, app_token, rows) == {"seen": [f"prompt:{rows[0]['id']}"]}
    body = today(client, phone)
    assert prompt_rows(body)[0]["seen"] is True
    assert body["counts"]["unseen"] == 0 and body["counts"]["attention"] == 1


def test_the_icon_badge_counts_what_today_counts_unread(client, app_token, uploader, runner):
    raise_prompt(client, app_token, uploader, runner, summary="npm test")
    body = today(client, app_token)

    def unread() -> dict[str, int]:
        return client.portal.call(hub_overview.unread_counts, client.app, None)

    counts = body["counts"]
    assert unread() == {"pro": counts["pro_unseen"], "perso": counts["perso_unseen"]}
    assert sum(unread().values()) == 1
    # Opened on the Mac: the phone's icon drops with it.
    seen(client, app_token, prompt_rows(body))
    assert unread() == {"pro": 0, "perso": 0}


def test_a_row_that_changes_is_unread_again(client, app_token):
    row = {"kind": "pr", "id": "widgets-412-ab12cd34", "version": "ci_fix|2026-11-26T14:20:00Z"}
    seen(client, app_token, [row])
    store = client.app.state.hub
    assert store.seen_versions() == {"pr:widgets-412-ab12cd34": "ci_fix|2026-11-26T14:20:00Z"}
    item = {"kind": "pr", "id": row["id"], "reason": "conflict_fix", "at": None}
    hub_overview.with_needs_you(SimpleNamespace(app=client.app), [item])  # type: ignore[arg-type]
    assert item["seen"] is False and item["version"] == "conflict_fix|"


def test_the_about_route_lists_handled(client, app_token):
    assert "needs_you_handled" in get(client, app_token, "/about")["features"]


@pytest.mark.parametrize(
    "kind", ["pr", "review", "build", "issue", "reminder", "handoff", "prompt"]
)
def test_a_row_marked_handled_leaves_until_it_changes(client, app_token, kind):
    store = client.app.state.hub
    request = SimpleNamespace(app=client.app)

    def row(reason="review_requested", at="2026-11-26T14:20:00Z"):
        return {"kind": kind, "id": "x-1", "reason": reason, "at": at}

    version = hub_overview.version_of(row())
    found = client.post(
        f"{BASE}/overview/seen",
        json={"items": [{"kind": kind, "id": "x-1", "version": version, "handled": True}]},
        headers=bearer(app_token),
    )
    assert found.status_code == 200, found.text
    assert store.seen_versions() == {f"{kind}:x-1": version}
    assert store.handled_versions() == {f"{kind}:x-1": version}
    same, newer, other = [row()], [row(at="2026-11-26T15:00:00Z")], [{**row(), "id": "x-2"}]
    for rows in (same, newer, other):
        hub_overview.with_needs_you(request, rows)  # type: ignore[arg-type]
    assert same == []
    assert [r["seen"] for r in newer] == [False]
    assert [r["id"] for r in other] == ["x-2"]


def test_an_opened_row_is_not_handled(client, app_token):
    row = {"kind": "pr", "id": "x-1", "version": "review_requested|t"}
    seen(client, app_token, [row])
    item = {"kind": "pr", "id": "x-1", "reason": "review_requested", "at": "t"}
    rows = [item]
    hub_overview.with_needs_you(SimpleNamespace(app=client.app), rows)  # type: ignore[arg-type]
    assert rows == [item] and item["seen"] is True


@pytest.mark.parametrize(
    "body, field",
    [
        (
            {"items": [{"kind": "pr", "id": "x", "version": "v", "handled": "yes"}]},
            "items[0].handled",
        ),
        ({}, "items"),
        ({"items": []}, "items"),
        ({"items": [{"kind": "spaceship", "id": "x", "version": ""}]}, "items[0].kind"),
        ({"items": [{"kind": "pr", "id": "a b", "version": ""}]}, "items[0].id"),
        ({"items": [{"kind": "pr", "id": "x"}]}, "items[0].version"),
        ({"items": ["pr:x"]}, "items[0]"),
    ],
)
def test_what_was_opened_is_validated(client, app_token, body, field):
    found = client.post(f"{BASE}/overview/seen", json=body, headers=bearer(app_token))
    assert found.status_code == 422 and found.json()["field"] == field


def settings(client, token, body=None, status=200):
    if body is None:
        found = client.get(f"{BASE}/needs-you/settings", headers=bearer(token))
    else:
        found = client.put(f"{BASE}/needs-you/settings", json=body, headers=bearer(token))
    assert found.status_code == status, found.text
    return found.json()


def test_mutes_and_sounds_are_shared_by_every_device(client, app_token, uploader, runner):
    first = settings(client, app_token)
    assert first["muted_repos"] == first["muted_machines"] == []
    assert first["sounds"]["session_prompt"] == "default"
    assert first["sound_choices"] == ["default", "none"]
    phone = pair(client, "app")
    settings(client, app_token, {"muted_machines": ["Mac"], "sounds": {"session_prompt": "none"}})
    # A device that mutes a repository keeps the other device's choices.
    after = settings(client, phone, {"muted_repos": ["widgets", "Widgets ", "widgets"]})
    assert after["muted_repos"] == ["widgets"] and after["muted_machines"] == ["Mac"]
    assert (
        after["sounds"]["session_prompt"] == "none" and after["sounds"]["pr_attention"] == "default"
    )
    # Muted: the prompt stays in Today, marked.
    raise_prompt(client, app_token, uploader, runner, summary="npm test")
    (row,) = prompt_rows(today(client, app_token))
    assert row["muted"] is True


@pytest.mark.parametrize(
    "body, field",
    [
        ({"muted_repos": "widgets"}, "muted_repos"),
        ({"muted_machines": ["x" * 101]}, "muted_machines"),
        ({"sounds": {"session_prompt": "chime"}}, "sounds.session_prompt"),
        ({"sounds": {"spaceship": "none"}}, "sounds"),
        ({"sounds": ["none"]}, "sounds"),
    ],
)
def test_the_settings_are_validated(client, app_token, body, field):
    found = client.put(f"{BASE}/needs-you/settings", json=body, headers=bearer(app_token))
    assert found.status_code == 422 and found.json()["field"] == field


# --- Pushes ------------------------------------------------------------------------------

PR_EVENT = Event(
    kind="pr.attention",
    item_id="widgets-412",
    space="perso",
    title="widgets #412",
    thread="repo:widgets",
)
PROMPT_EVENT = Event(
    kind="session.prompt",
    item_id="rp_1",
    space="perso",
    title="Claude Code on Mac asks",
    thread="sessions",
    machine="Mac",
    repo="gadgets",
)


def test_a_muted_repository_or_computer_pushes_nothing():
    rules = PushRules.parse({"muted_repos": ["Widgets"], "muted_machines": ["mac"]})
    assert rules.mutes(PR_EVENT) and rules.mutes(PROMPT_EVENT)
    assert not PushRules.parse({"muted_repos": ["gizmo"]}).mutes(PR_EVENT)
    assert PushRules.parse({"muted_repos": ["gadgets"]}).mutes(PROMPT_EVENT)
    assert PushRules.of("not json") == PushRules()


def test_a_silent_category_sends_its_banner_without_sound():
    prefs = Prefs.of({})
    loud = alert_payload(PR_EVENT, "n_1", prefs, None, strings("en"))
    quiet = alert_payload(PR_EVENT, "n_1", prefs, None, strings("en"), sound="none")
    assert loud["aps"]["sound"] == "default" and "sound" not in quiet["aps"]
    assert quiet["aps"]["alert"]["title"] == "widgets #412"


@pytest.fixture
def store(tmp_path):
    hub = HubStore(tmp_path / "hub.sqlite", now=lambda: NOW)
    yield hub
    hub.close()


def test_the_push_center_follows_the_users_rules(store):
    async def run():
        transport = FakeTransport()
        center = PushCenter(store, transport, "UTC", clock=lambda: NOW)
        register(store, "ab" * 32)
        rules = {"muted_repos": ["widgets"], "sounds": {"session_prompt": "none"}}
        store.set_state(PUSH_RULES, json.dumps(rules))
        muted = center.notify(PR_EVENT)
        sent = center.notify(PROMPT_EVENT)
        await center.flush()
        return muted, sent, transport

    muted, sent, transport = asyncio.run(run())
    assert muted is None and sent is not None
    (push,) = transport.sent
    assert push.payload["hub"]["kind"] == "session.prompt" and "sound" not in push.payload["aps"]


class Unread:
    """The overview's unread rows as the push center reads them, by computer."""

    def __init__(self, pro: int, perso: int) -> None:
        self.counts = {"pro": pro, "perso": perso}
        self.asked: list[str | None] = []
        self.fails = False

    async def __call__(self, machine: str | None) -> dict[str, int]:
        self.asked.append(machine)
        if self.fails:
            raise RuntimeError("the overview could not be read")
        return dict(self.counts)


def badges(transport) -> dict[str, int]:
    return {p.token: p.payload["aps"]["badge"] for p in transport.sent if p.collapse_id == "badge"}


def test_the_icon_badge_is_the_unread_count_for_an_app_that_counts_it(store):
    phone, mac, older, pro = "ab" * 32, "cd" * 32, "ef" * 32, "12" * 32

    async def run():
        transport = FakeTransport()
        center = PushCenter(store, transport, "UTC", clock=lambda: NOW)
        center.unread = unread = Unread(pro=2, perso=1)
        register(store, phone, badge_unread=True)
        register(store, mac, machine="mac", badge_unread=True)
        register(store, older)
        register(store, pro, badge="pro", badge_unread=True)
        center.notify(PROMPT_EVENT)
        await center.flush()
        alerts = {p.token: p.payload["aps"].get("badge") for p in transport.sent}
        # Read as each push leaves, by the device's computer; never for the older app.
        assert sorted(map(str, unread.asked)) == ["None", "None", "mac"]
        transport.sent.clear()
        # A row opened on the Mac: one fewer unread, a badge push to every device counting it.
        unread.counts["perso"] = 0
        center.refresh_devices({"overview"}, [])
        await center.flush()
        lowered = badges(transport)
        transport.sent.clear()
        # Nothing moved: no badge push again.
        center.refresh_devices({"overview"}, [])
        await center.flush()
        again = badges(transport)
        transport.sent.clear()
        # A failed read leaves the icon as it is.
        unread.fails = True
        center.notify(PROMPT_EVENT)
        await center.flush()
        return alerts, lowered, again, transport

    alerts, lowered, again, transport = asyncio.run(run())
    # The older app keeps the attention count (nothing in the copy here).
    assert alerts == {phone: 3, mac: 3, older: 0, pro: 2}
    assert lowered == {phone: 2, mac: 2}
    assert again == {}
    failed = {p.token: p.payload["aps"].get("badge") for p in transport.sent}
    assert failed == {phone: None, mac: None, older: 0, pro: None}


# --- Deployments -------------------------------------------------------------------------


def a_deployment(can_approve=True) -> dict:
    return {
        "id": "d_0a1b2c3d",
        "url": "https://github.com/acme/widgets/actions/runs/42",
        "repo": "widgets",
        "workflow": "deploy",
        "created": "2026-11-26T14:00:00Z",
        "environments": [{"name": "production", "can_approve": can_approve}],
        "can_approve": can_approve,
    }


class FakeGitHub:
    def __init__(self, now):
        self.clock = now

    def now(self):
        return self.clock


def test_deployments_come_from_the_last_read_only():
    github = FakeGitHub(NOW)
    deployments = Deployments(github)  # type: ignore[arg-type]
    assert deployments.last(timedelta(minutes=30)) is None
    listing = Listing([a_deployment()], 1, [], "2026-11-26T14:20:00Z")
    deployments._kept = (NOW, listing)
    assert deployments.last(timedelta(minutes=30)) is listing
    github.clock = NOW + timedelta(hours=1)
    assert deployments.last(timedelta(minutes=30)) is None


async def test_a_deployment_the_user_may_review_waits_in_today():
    github = FakeGitHub(NOW)
    deployments = Deployments(github)  # type: ignore[arg-type]
    listing = Listing(
        [a_deployment(), {**a_deployment(False), "id": "d_ffff0000"}], 1, [], "2026-11-26T14:20:00Z"
    )
    deployments._kept = (NOW, listing)
    ctx = SimpleNamespace(space=lambda kind, item: "pro")
    request = SimpleNamespace(
        query_params={"needs_you": "1"},
        app=SimpleNamespace(state=SimpleNamespace(hub_deployments=deployments)),
    )
    (row,) = (await hub_needs_you.needs_you_items(request, ctx))["attention"]  # type: ignore[arg-type]
    assert (row["kind"], row["id"], row["reason"], row["severity"]) == (
        "deployment",
        "d_0a1b2c3d",
        "deploy_waiting",
        3,
    )
    assert row["ref"] == "widgets · production" and row["needs_answer"] is True
    assert row["url"].endswith("/runs/42") and row["space"] == "pro"
    request.query_params = {}
    assert await hub_needs_you.needs_you_items(request, ctx) == {}  # type: ignore[arg-type]
