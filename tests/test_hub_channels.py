"""WhatsApp that needs the user, in Lineup (hub_channels.py): the row of "Needs you", the
channel's problem in Settings, one push per incident, all cleared when WhatsApp works."""

import asyncio
from datetime import UTC, datetime
from types import SimpleNamespace

from lineup_agent.hub_channels import watch_whatsapp
from lineup_agent.hub_push import PushCenter
from lineup_agent.whatsapp_watchdog import SessionWatchdog
from tests.test_hub_needs_you import BASE, app_token, client, store, today  # noqa: F401
from tests.test_hub_push import FakeTransport, register

NOW = datetime(2026, 12, 14, 9, 0, tzinfo=UTC)


class Session:
    """WAHA's session as the watchdog reads it."""

    def __init__(self, status: str) -> None:
        self.status = status
        self.restarts = 0

    async def session_info(self):
        return {"status": self.status, "engine": {"gows": {"connected": False}}}

    async def restart_session(self):
        self.restarts += 1


def a_watchdog(path, status="SCAN_QR_CODE") -> SessionWatchdog:
    return SessionWatchdog(Session(status), path, clock=lambda: NOW, after_seconds=0)


def channel_rows(body: dict) -> list[dict]:
    return [item for item in body["attention"] if item["kind"] == "channel"]


def whatsapp_entry(hub, token) -> dict:
    answer = hub.get(f"{BASE}/main-channels", headers={"Authorization": f"Bearer {token}"})
    assert answer.status_code == 200, answer.text
    return next(c for c in answer.json()["channels"] if c["id"] == "whatsapp")


def test_the_app_shows_whatsapp_while_it_needs_the_user(client, app_token, tmp_path):  # noqa: F811
    dog = a_watchdog(tmp_path / "w.json")
    client.app.state.whatsapp_watchdog = dog
    try:
        assert channel_rows(today(client, app_token)) == []
        assert whatsapp_entry(client, app_token)["problem"] is None
        asyncio.run(dog.failed())
        (row,) = channel_rows(today(client, app_token))
        assert row["id"] == "whatsapp" and row["title"] == "WhatsApp"
        assert row["reason"] == "channel_relink" and row["tone"] == "attention"
        assert row["at"] == "2026-12-14T09:00:00Z" and row["seen"] is False
        assert "version" in row and row["needs_answer"] is False
        # An older app, which never asks for the whole "Needs you", sees nothing new.
        assert channel_rows(today(client, app_token, needs_you=False)) == []
        problem = whatsapp_entry(client, app_token)["problem"]
        assert problem["state"] == "relink" and problem["status"] == "SCAN_QR_CODE"
        # Opened on one device: read on all, like any row.
        seen = client.post(
            f"{BASE}/overview/seen",
            json={"items": [{"kind": "channel", "id": "whatsapp", "version": row["version"]}]},
            headers={"Authorization": f"Bearer {app_token}"},
        )
        assert seen.status_code == 200, seen.text
        assert channel_rows(today(client, app_token))[0]["seen"] is True
        # WhatsApp works again: the row and the problem leave by themselves.
        asyncio.run(dog.worked())
        assert channel_rows(today(client, app_token)) == []
        assert whatsapp_entry(client, app_token)["problem"] is None
    finally:
        client.app.state.whatsapp_watchdog = None


def test_one_push_per_incident_cleared_when_whatsapp_works(store, tmp_path):  # noqa: F811
    path = tmp_path / "w.json"

    async def run():
        transport = FakeTransport()
        center = PushCenter(store, transport, "UTC", clock=lambda: NOW)
        register(store, "ab" * 32)
        settings = SimpleNamespace(language="fr")
        app = SimpleNamespace(state=SimpleNamespace(settings=settings, hub_push=center, hub=store))
        dog = a_watchdog(path)
        watch_whatsapp(app, dog)
        # Every failed read, a state that changes within the incident: one push.
        for _ in range(5):
            await dog.failed()
        dog._session.status = "FAILED"
        dog._next_check = None
        await dog.failed()
        await center.flush()
        sent = list(transport.sent)
        # The server starts again while WhatsApp is still down: no push again.
        again = a_watchdog(path, status="FAILED")
        watch_whatsapp(app, again)
        await again.failed()
        await center.flush()
        repeated = [p for p in transport.sent if p not in sent]
        await again.worked()
        return sent, repeated, store.clear_notifications([("channel", "whatsapp")])

    sent, repeated, left = asyncio.run(run())
    alerts = [p for p in sent if p.payload.get("aps", {}).get("alert")]
    (push,) = alerts
    assert push.payload["hub"]["kind"] == "channel.down"
    assert push.payload["aps"]["alert"]["title"].endswith("WhatsApp ne répond plus")
    assert "QR" in push.payload["aps"]["alert"]["body"]
    assert [p for p in repeated if p.payload.get("aps", {}).get("alert")] == []
    # worked() cleared it already: nothing left to clear.
    assert left == []
