import asyncio
import hashlib
import hmac
import json
import logging
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
from fastapi import FastAPI
from pydantic import SecretStr

from lineup_agent import main
from lineup_agent.hub import install
from lineup_agent.hub_cache import HubCache
from lineup_agent.hub_features import FeatureSwitches
from lineup_agent.hub_push import PushCenter
from lineup_agent.hub_store import HubStore
from lineup_agent.hub_webhook import (
    MAX_LISTED_COMMITS,
    BadSignatures,
    HubWebhook,
    PushedFiles,
    pushed_files,
    router,
    signed,
)
from lineup_agent.tools.assistant_notes import NotesRepo
from tests.test_hub_cache import CRYPT, REPO_FILES, FakeGitHub
from tests.test_hub_push import FakeTransport

SECRET = "s3cret"
REPO = "me/config"
BASE = "/hub/v1"
AFTER = "9f2c1ab" + "0" * 33


def push_event(*commits: dict, **extra) -> dict:
    return {
        "ref": "refs/heads/main",
        "before": "1" * 40,
        "after": AFTER,
        "repository": {"full_name": "Me/Config", "default_branch": "main"},
        "commits": list(commits) or [{"added": [], "modified": ["reminders/a.md"], "removed": []}],
        **extra,
    }


def signature(raw: bytes, secret: str = SECRET) -> str:
    return "sha256=" + hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()


# --- Signature and payload ---------------------------------------------------------------


def test_the_signature_is_checked_over_the_raw_body():
    raw = b'{"zen": "Keep it logically awesome."}'
    assert signed(raw, signature(raw), SECRET)
    assert signed(raw, signature(raw).upper().replace("SHA256", "sha256"), SECRET)
    assert not signed(raw + b" ", signature(raw), SECRET)
    assert not signed(raw, signature(raw, "other"), SECRET)
    assert not signed(raw, signature(raw).replace("sha256", "sha1"), SECRET)
    assert not signed(raw, "", SECRET)
    assert not signed(raw, "sha256=", SECRET)
    assert not signed(raw, "sha256=" + "é" * 64, SECRET)
    assert not signed(raw, signature(raw)[:-1], SECRET)


def test_a_push_names_the_files_of_all_its_commits():
    pushed = pushed_files(
        push_event(
            {"added": ["handoffs/b.md"], "modified": ["reminders/a.md", 3], "removed": None},
            {"added": [], "modified": [], "removed": ["pr-watch/x.json"]},
            "not a commit",
        ),
        REPO,
    )
    assert pushed == PushedFiles(
        frozenset({"handoffs/b.md", "reminders/a.md", "pr-watch/x.json"}), AFTER, False
    )


@pytest.mark.parametrize(
    "change",
    [
        {"repository": {"full_name": "someone/else", "default_branch": "main"}},
        {"repository": "me/config"},
        {"ref": "refs/heads/feature"},
        {"ref": "refs/tags/v1"},
        {"deleted": True},
        {"after": "0" * 40},
    ],
)
def test_anything_but_a_push_to_the_config_repos_default_branch_is_ignored(change):
    assert pushed_files({**push_event(), **change}, REPO) is None
    assert pushed_files(push_event(), None) is None


@pytest.mark.parametrize(
    "change",
    [
        {"forced": True},
        {"commits": []},
        {"commits": [{"modified": ["reminders/a.md"]}] * MAX_LISTED_COMMITS},
        {
            "commits": [
                {"modified": ["reminders/a.md"]},
                {"added": [f"x/{n}" for n in range(2000)], "modified": ["y"] * 1000},
            ]
        },
    ],
)
def test_a_push_whose_file_lists_may_be_short_reads_everything(change):
    pushed = pushed_files({**push_event(), **change}, REPO)
    assert pushed is not None and pushed.full


def test_a_push_with_an_odd_after_keeps_no_commit():
    pushed = pushed_files({**push_event(), "after": "HEAD"}, REPO)
    assert pushed is not None and pushed.commit is None


# --- Coalescing --------------------------------------------------------------------------


class RecordingCache:
    def __init__(self) -> None:
        self.calls: list[tuple] = []
        self.gate: asyncio.Event | None = None
        self.started = asyncio.Event()
        self.fail = False

    def covers(self, path: str) -> bool:
        return path.startswith(("reminders/", "handoffs/", "pr-watch/"))

    async def refresh_paths(self, paths, why="webhook", commit=None):
        self.calls.append(("paths", tuple(sorted(paths)), why, commit))
        self.started.set()
        if self.gate is not None:
            await self.gate.wait()
        if self.fail:
            raise RuntimeError("boom")
        return []

    async def refresh(self, why="manual"):
        self.calls.append(("full", why))
        return []

    def failed(self, paths=None) -> bool:
        return False


async def settle(hook: HubWebhook) -> None:
    for _ in range(100):
        if hook._task is None or hook._task.done():
            return
        await asyncio.sleep(0.005)
    raise AssertionError("the webhook refresh never ended")


async def test_pushes_close_together_make_one_refresh_of_all_their_paths():
    cache = RecordingCache()
    hook = HubWebhook(cache, delay=0.02)
    assert hook.queue(PushedFiles(frozenset({"reminders/a.md", "README.md"}), "a" * 40, False))
    assert hook.queue(PushedFiles(frozenset({"handoffs/b.md"}), "b" * 40, False))
    assert cache.calls == []
    await settle(hook)
    assert cache.calls == [("paths", ("handoffs/b.md", "reminders/a.md"), "webhook", "b" * 40)]


async def test_a_push_touching_nothing_cached_queues_nothing():
    cache = RecordingCache()
    hook = HubWebhook(cache, delay=0.01)
    assert not hook.queue(PushedFiles(frozenset({"README.md"}), None, False))
    assert hook._task is None


async def test_a_full_push_reads_everything():
    cache = RecordingCache()
    hook = HubWebhook(cache, delay=0.01)
    hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False))
    hook.queue(PushedFiles(frozenset(), None, True))
    await settle(hook)
    assert cache.calls == [("full", "webhook")]


async def test_a_push_arriving_during_a_refresh_gets_its_own_right_after():
    cache = RecordingCache()
    cache.gate = asyncio.Event()
    hook = HubWebhook(cache, delay=0.01)
    hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False))
    await asyncio.wait_for(cache.started.wait(), 1)
    hook.queue(PushedFiles(frozenset({"handoffs/b.md"}), "c" * 40, False))
    cache.gate.set()
    await settle(hook)
    assert [call[1] for call in cache.calls] == [("reminders/a.md",), ("handoffs/b.md",)]


async def test_a_failed_refresh_is_logged_and_the_next_push_still_runs(caplog):
    cache = RecordingCache()
    cache.fail = True
    hook = HubWebhook(cache, delay=0.01)
    hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False))
    await settle(hook)
    assert "webhook refresh failed" in caplog.text
    cache.fail = False
    hook.queue(PushedFiles(frozenset({"reminders/b.md"}), None, False))
    await settle(hook)
    assert len(cache.calls) == 2


async def test_closing_stops_a_pending_refresh():
    cache = RecordingCache()
    hook = HubWebhook(cache, delay=10)
    hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False))
    await hook.aclose()
    assert hook._task.cancelled() and cache.calls == []
    await hook.aclose()


def test_the_last_500_deliveries_are_remembered():
    hook = HubWebhook(RecordingCache())
    assert not hook.repeated("d-1") and not hook.repeated(None)
    hook.remember("d-1")
    hook.remember(None)
    assert hook.repeated("d-1")
    for n in range(500):
        hook.remember(f"x-{n}")
    assert not hook.repeated("d-1")


async def test_a_delivery_whose_refresh_failed_is_forgotten():
    cache = RecordingCache()
    cache.fail = True
    hook = HubWebhook(cache, delay=0.01)
    hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False), "d-1")
    hook.remember("d-1")
    hook.remember("d-2")
    await settle(hook)
    assert not hook.repeated("d-1") and hook.repeated("d-2")


@pytest.mark.parametrize("full", [False, True])
async def test_a_delivery_github_failed_to_serve_is_forgotten(tmp_path: Path, full):
    github = FakeGitHub(REPO_FILES)
    async with httpx.AsyncClient(transport=httpx.MockTransport(github.handle)) as http:
        writer = NotesRepo(http, "ghp_test", REPO, crypt=CRYPT)
        cache = HubCache(writer, tmp_path / "cache.json", tasks_path="assistant/tasks")
        await cache.refresh("startup")
        hook = HubWebhook(cache, delay=0.01)
        hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, False), "d-1")
        hook.remember("d-1")
        await settle(hook)
        assert hook.repeated("d-1")
        github.down = True
        hook.queue(PushedFiles(frozenset({"reminders/a.md"}), None, full), "d-2")
        hook.remember("d-2")
        await settle(hook)
        assert cache.freshness()["errors"]
        assert not hook.repeated("d-2") and hook.repeated("d-1")


def test_bad_signatures_are_counted_per_address():
    clock = SimpleNamespace(now=100.0)
    counted = BadSignatures(limit=2, window=60, clock=lambda: clock.now)
    for _ in range(2):
        counted.failed("1.2.3.4")
        assert counted.wait("1.2.3.4") == 0
    counted.failed("1.2.3.4")
    assert counted.wait("1.2.3.4") == 60 and counted.wait("5.6.7.8") == 0
    clock.now += 61
    assert counted.wait("1.2.3.4") == 0


# --- The route ---------------------------------------------------------------------------


def webhook_app(secret: str | None = SECRET, hook=True) -> tuple[FastAPI, HubWebhook | None]:
    app = FastAPI()
    install(app)
    app.include_router(router)
    app.state.settings = SimpleNamespace(
        hub_webhook_secret=SecretStr(secret) if secret is not None else None,
        notes_repo=REPO,
    )
    app.state.hub_webhook = HubWebhook(RecordingCache(), delay=0.01) if hook else None
    return app, app.state.hub_webhook


async def deliver(
    app: FastAPI,
    payload=None,
    event="push",
    delivery="72d3162e-cc78-11e3-81ab-4c9367dc0958",
    raw: bytes | None = None,
    sign: str | bytes | None = None,
) -> httpx.Response:
    raw = raw if raw is not None else json.dumps(payload or push_event()).encode()
    headers = {"Content-Type": "application/json", "X-GitHub-Event": event}
    if delivery:
        headers["X-GitHub-Delivery"] = delivery
    headers["X-Hub-Signature-256"] = sign if sign is not None else signature(raw)
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as client:
        return await client.post(f"{BASE}/github/webhook", content=raw, headers=headers)


async def test_a_signed_push_is_queued_at_once():
    app, hook = webhook_app()
    answer = await deliver(app)
    assert answer.status_code == 202
    assert answer.json() == {"queued": True}
    assert answer.headers["Cache-Control"] == "no-store"
    assert hook.pending
    await settle(hook)
    assert hook.cache.calls == [("paths", ("reminders/a.md",), "webhook", AFTER)]


async def test_with_the_dev_activity_turned_off_in_the_app_a_signed_delivery_answers_404(
    tmp_path: Path,
):
    app, hook = webhook_app()
    env = SimpleNamespace(hub_dev=True, notes_repo=REPO, github_token=SecretStr("t"))
    app.state.settings.hub_dev = True
    app.state.hub_features = {"dev"}
    app.state.hub_switches = FeatureSwitches(tmp_path / "features.json", env)
    assert (await deliver(app)).status_code == 202
    app.state.hub_switches.set("dev", False, "test")
    answer = await deliver(app, delivery="82d3162e-cc78-11e3-81ab-4c9367dc0958")
    assert answer.status_code == 404 and answer.json()["code"] == "not_found"
    await settle(hook)
    assert len(hook.cache.calls) == 1


@pytest.mark.parametrize("secret", [None, ""])
async def test_without_a_secret_there_is_no_webhook(secret):
    app, _ = webhook_app(secret)
    answer = await deliver(app)
    assert answer.status_code == 404 and answer.json()["code"] == "not_found"


async def test_a_bad_or_missing_signature_is_refused(caplog):
    app, hook = webhook_app()
    with caplog.at_level(logging.WARNING):
        bad = await deliver(app, sign=signature(b"other body"))
    assert bad.status_code == 401 and bad.json()["code"] == "unauthorized"
    assert (await deliver(app, sign="")).status_code == 401
    latin = ("sha256=" + "é" * 64).encode("latin-1")
    assert (await deliver(app, sign=latin)).status_code == 401
    assert not hook.pending
    assert "bad signature" in caplog.text


async def test_a_delivery_without_a_well_formed_signature_is_refused_unread():
    app, _ = webhook_app()
    huge = b" " * (5 * 1024 * 1024 + 1)
    for sign in ("", "sha1=" + "0" * 40, "sha256=xyz"):
        answer = await deliver(app, raw=huge, sign=sign)
        assert answer.status_code == 401


async def test_an_address_sending_bad_signatures_is_turned_away_for_a_while(caplog):
    app, hook = webhook_app()
    for _ in range(11):
        assert (await deliver(app, sign=signature(b"forged"))).status_code == 401
    for sign in (signature(b"forged"), "", "sha256=xyz"):
        answer = await deliver(app, sign=sign)
        assert answer.status_code == 429 and answer.json()["code"] == "rate_limited"
        assert int(answer.headers["Retry-After"]) > 0
    assert not hook.pending


async def test_a_signed_delivery_from_a_blocked_address_still_goes_through():
    # GitHub sends every user's webhooks from the same addresses.
    app, hook = webhook_app()
    for _ in range(11):
        await deliver(app, sign=signature(b"other secret's body"))
    assert (await deliver(app, sign="")).status_code == 429
    answer = await deliver(app)
    assert answer.status_code == 202
    await settle(hook)
    assert hook.cache.calls == [("paths", ("reminders/a.md",), "webhook", AFTER)]


async def test_only_bad_signatures_count_toward_a_block():
    app, hook = webhook_app()
    for n in range(30):
        assert (await deliver(app, delivery=f"signed-{n}")).status_code == 202
    answers = [(await deliver(app, sign=signature(b"forged"))).status_code for _ in range(11)]
    assert answers == [401] * 11
    assert (await deliver(app, sign=signature(b"forged"))).status_code == 429
    assert (await deliver(app, delivery="signed-last")).status_code == 202
    await settle(hook)


async def test_the_signature_is_checked_before_the_block_on_every_delivery():
    app, _ = webhook_app()
    app.state.hub_webhook_bad_signatures = counted = BadSignatures(limit=1, window=600)
    counted.failed("127.0.0.1")
    counted.failed("127.0.0.1")
    assert counted.wait("127.0.0.1") > 0
    assert (await deliver(app, sign=signature(b"forged"))).status_code == 429
    assert (await deliver(app, raw=b"{not json")).status_code == 400
    assert (await deliver(app, event="ping", delivery="p-1")).status_code == 204


async def test_a_redelivery_after_a_bad_request_is_processed():
    app, hook = webhook_app()
    assert (await deliver(app, raw=b"{not json")).status_code == 400
    assert (await deliver(app)).status_code == 202
    await settle(hook)
    assert len(hook.cache.calls) == 1


async def test_an_odd_delivery_id_is_neither_remembered_nor_logged(caplog):
    app, hook = webhook_app()
    odd = "evil id\twith tabs"
    with caplog.at_level(logging.INFO):
        assert (await deliver(app, delivery=odd)).status_code == 202
        await settle(hook)
        assert (await deliver(app, delivery=odd)).status_code == 202
    await settle(hook)
    assert odd not in caplog.text and "Hub webhook push:" in caplog.text
    assert len(hook.cache.calls) == 2


async def test_without_a_cache_a_signed_delivery_answers_404():
    app, _ = webhook_app(hook=False)
    assert (await deliver(app)).status_code == 404
    assert (await deliver(app, sign="sha256=00")).status_code == 401


async def test_a_ping_and_other_events_are_answered_and_ignored():
    app, hook = webhook_app()
    ping = await deliver(app, {"zen": "Speak like a human.", "hook_id": 1}, event="ping")
    assert ping.status_code == 204
    other = await deliver(app, push_event(), event="issues", delivery="d-2")
    assert other.status_code == 204
    assert not hook.pending


async def test_a_repeated_delivery_is_answered_and_ignored():
    app, hook = webhook_app()
    assert (await deliver(app)).status_code == 202
    await settle(hook)
    assert (await deliver(app)).status_code == 204
    await settle(hook)
    assert len(hook.cache.calls) == 1


async def test_a_push_elsewhere_is_ignored():
    app, hook = webhook_app()
    feature = {**push_event(), "ref": "refs/heads/feature"}
    assert (await deliver(app, feature)).status_code == 204
    assert not hook.pending


@pytest.mark.parametrize("raw", [b"{not json", b"[1, 2]", b"NaN"])
async def test_a_body_that_is_no_json_object_is_a_bad_request(raw):
    app, _ = webhook_app()
    answer = await deliver(app, raw=raw)
    assert answer.status_code == 400 and answer.json()["code"] == "bad_request"


async def test_a_body_over_five_mebibytes_is_too_large():
    app, _ = webhook_app()
    answer = await deliver(app, raw=b" " * (5 * 1024 * 1024 + 1))
    assert answer.status_code == 413 and answer.json()["code"] == "too_large"


# --- From GitHub's push to a notification ------------------------------------------------


async def test_a_push_refreshes_its_paths_and_the_diff_becomes_a_notification(tmp_path: Path):
    github = FakeGitHub(REPO_FILES)
    async with httpx.AsyncClient(transport=httpx.MockTransport(github.handle)) as http:
        writer = NotesRepo(http, "ghp_test", REPO, crypt=CRYPT)
        cache = HubCache(writer, tmp_path / "cache.json", tasks_path="assistant/tasks")
        await cache.refresh("startup")
        store = HubStore(tmp_path / "hub.sqlite")
        code = store.mint_code("app", None, "agent").code
        phone, _ = store.pair(code, None, "ios", None, None, "iPhone")
        store.set_push(phone.id, "aa" * 32, "production", {})
        apns = FakeTransport()
        push = PushCenter(store, apns, "Europe/Paris", cache=cache)
        app, _ = webhook_app()
        app.state.hub_webhook = hook = HubWebhook(cache, delay=0.01)
        path = "handoffs/2026-11-26-fix-the-ci.md"
        github.set(path, "---\ntitle: Fix the CI\nfrom: mac\n---\n\n## Goal\n")
        commit = {"added": [path], "modified": [], "removed": []}
        answer = await deliver(app, push_event(commit))
        assert answer.status_code == 202
        await settle(hook)
        assert cache.file(path) is not None
        assert cache.freshness()["refreshed_by"] == "webhook"
        await push.flush()
        alert = next(p for p in apns.sent if p.push_type == "alert")
        assert alert.payload["aps"]["alert"] == {
            "title": "Needs you · Handoff from mac",
            "body": "Fix the CI",
        }
        silent = next(p for p in apns.sent if p.push_type == "background")
        assert silent.payload["hub"]["changed"] == ["handoffs"]
        store.close()


# --- Wiring ------------------------------------------------------------------------------


def test_the_app_mounts_the_webhook_and_push_routes_and_starts_without_apns(monkeypatch, tmp_path):
    from fastapi.testclient import TestClient

    from lineup_agent.config import get_settings

    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("HUB_WEBHOOK_SECRET", SECRET)
    get_settings.cache_clear()
    try:
        with TestClient(main.app) as client:
            assert main.app.state.hub_push.enabled is False
            assert main.app.state.hub_webhook is None
            raw = json.dumps(push_event()).encode()
            headers = {"X-GitHub-Event": "push", "X-Hub-Signature-256": signature(raw)}
            answer = client.post(f"{BASE}/github/webhook", content=raw, headers=headers)
            assert answer.status_code == 404
            assert client.put(f"{BASE}/devices/me/push", json={}).status_code == 401
    finally:
        get_settings.cache_clear()


# --- Deliveries for the GitHub sync -----------------------------------------------------------


class RecordingSync:
    def __init__(self) -> None:
        self.kicks: list[tuple[str, str]] = []

    def kick(self, event: str, payload: dict) -> bool:
        self.kicks.append((event, payload.get("action", "")))
        return True


def pr_event(action: str = "opened") -> dict:
    return {
        "action": action,
        "repository": {"full_name": "acme/widgets"},
        "sender": {"login": "jane"},
        "pull_request": {"html_url": "https://github.com/acme/widgets/pull/1", "title": "x"},
    }


async def test_a_signed_pr_delivery_goes_to_the_github_sync():
    app, hook = webhook_app()
    sync = app.state.hub_github_sync = RecordingSync()
    answer = await deliver(app, pr_event(), event="pull_request", delivery="d-pr-1")
    assert answer.status_code == 202 and answer.json() == {"queued": True}
    assert sync.kicks == [("pull_request", "opened")]
    assert not hook.pending
    # Remembered: a redelivery is ignored.
    again = await deliver(app, pr_event(), event="pull_request", delivery="d-pr-1")
    assert again.status_code == 204 and len(sync.kicks) == 1
    run = await deliver(
        app,
        {"repository": {"full_name": "acme/widgets"}, "workflow_run": {}},
        event="workflow_run",
        delivery="d-run",
    )
    assert run.status_code == 202 and sync.kicks[-1] == ("workflow_run", "")
    other = await deliver(app, pr_event(), event="deployment", delivery="d-other")
    assert other.status_code == 204 and len(sync.kicks) == 2


async def test_without_the_github_sync_a_pr_delivery_is_ignored():
    app, hook = webhook_app()
    answer = await deliver(app, pr_event(), event="pull_request", delivery="d-pr-2")
    assert answer.status_code == 204
    assert not hook.pending
