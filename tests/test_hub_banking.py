"""The Bank accounts screen's routes (hub_banking.py): the list, a consent started and
brought back by the bank's redirect, a refresh, a removal, an alert removed; off without
the feature. No network: the provider is the simulated one of test_banking."""

from __future__ import annotations

import json
from pathlib import Path

import httpx
import pytest
from cryptography.fernet import Fernet
from fastapi import FastAPI
from test_banking import FakeProvider
from test_hub_autonomy import _pair

from lineup_agent import main
from lineup_agent.banking import CALLBACK_PATH, Banking, BankStore
from lineup_agent.hub import install
from lineup_agent.hub_banking import router
from lineup_agent.hub_store import HubStore

BASE = "/hub/v1"


@pytest.fixture
async def hub(tmp_path: Path):
    app = FastAPI()
    install(app)
    app.include_router(router)
    app.add_api_route(CALLBACK_PATH, main.banking_callback)
    store = HubStore(tmp_path / "hub" / "hub.sqlite")
    app.state.hub = store
    provider = FakeProvider()
    app.state.banking = Banking(
        provider,
        BankStore(tmp_path / "banking.json", Fernet.generate_key().decode()),
        "https://agent.example.com",
    )
    token = _pair(store, "app", "ios", None)
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as http:
        http.headers["Authorization"] = f"Bearer {token}"
        yield http, app


async def test_the_screen_connects_lists_refreshes_and_removes(hub):
    http, app = hub
    empty = (await http.get(f"{BASE}/banking")).json()
    assert empty["connections"] == [] and empty["alerts"] == [] and empty["last_sync"] is None
    assert empty["callback_url"] == "https://agent.example.com/v1/banking/callback"

    banks = await http.get(f"{BASE}/banking/banks", params={"country": "fr", "q": "normandie"})
    assert [b["name"] for b in banks.json()["banks"]] == ["Crédit Agricole Normandie"]
    bad = await http.get(f"{BASE}/banking/banks", params={"country": "France"})
    assert bad.status_code == 400 and bad.json()["code"] == "invalid"

    started = await http.post(
        f"{BASE}/banking/connections", json={"bank": "Crédit Agricole Normandie", "country": "FR"}
    )
    assert started.status_code == 201
    flow = started.json()["flow"]
    assert flow["status"] == "waiting" and flow["authorize_url"].startswith("https://auth.")
    state = flow["authorize_url"].split("state=")[1]

    # The bank sends the browser back: no device token on that request, the state does it.
    bare = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://hub")
    async with bare:
        lost = await bare.get(CALLBACK_PATH, params={"state": "unknown", "code": "ok"})
        assert lost.status_code == 404
        back = await bare.get(CALLBACK_PATH, params={"state": state, "code": "ok"})
    assert back.status_code == 303
    assert back.headers["Location"] == f"/lineup/settings/banking?flow={flow['id']}"

    followed = (await http.get(f"{BASE}/banking/flows/{flow['id']}")).json()["flow"]
    assert followed["status"] == "done" and followed["authorize_url"] is None
    connection = followed["connection"]
    assert (
        connection["bank"] == "Crédit Agricole Normandie" and connection["status"] == "authorized"
    )
    assert [a["iban_tail"] for a in connection["accounts"]] == ["0123", "0987"]
    assert connection["accounts"][0]["balance"] is None
    assert (await http.get(f"{BASE}/banking/flows/bf_000000000000")).status_code == 404

    refreshed = await http.post(f"{BASE}/banking/connections/{connection['id']}/refresh")
    assert refreshed.json()["connection"]["accounts"][0]["balance"]["amount"] == 1234.56
    listed = (await http.get(f"{BASE}/banking")).json()
    assert [c["id"] for c in listed["connections"]] == [connection["id"]]
    text = json.dumps(listed)
    assert "sess-ok" not in text and "FR76" not in text

    alert = app.state.banking.add_alert("balance_below", 100, None)
    assert (await http.get(f"{BASE}/banking")).json()["alerts"][0]["id"] == alert.id
    assert (await http.delete(f"{BASE}/banking/alerts/{alert.id}")).status_code == 204
    assert (await http.delete(f"{BASE}/banking/alerts/ba_zzzzzzzz")).status_code == 204
    assert (await http.get(f"{BASE}/banking")).json()["alerts"] == []

    given_up = await http.post(
        f"{BASE}/banking/connections", json={"bank": "Boursorama", "country": "FR"}
    )
    assert (
        await http.delete(f"{BASE}/banking/flows/{given_up.json()['flow']['id']}")
    ).status_code == 204
    assert (await http.get(f"{BASE}/banking/flows/{given_up.json()['flow']['id']}")).json()["flow"][
        "status"
    ] == "declined"

    assert (await http.delete(f"{BASE}/banking/connections/{connection['id']}")).status_code == 204
    assert (await http.get(f"{BASE}/banking")).json()["connections"] == []
    assert app.state.banking.provider.revoked == ["sess-ok"]


async def test_a_consent_started_by_the_app_goes_back_to_the_app(hub):
    http, app = hub
    bare = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://hub")
    async with bare:
        for params in ({"code": "ok"}, {"error": "access_denied"}):
            started = await http.post(
                f"{BASE}/banking/connections",
                json={"bank": "Crédit Agricole Normandie", "country": "FR", "return_to": "app"},
            )
            flow = started.json()["flow"]
            state = flow["authorize_url"].split("state=")[1]
            back = await bare.get(CALLBACK_PATH, params={"state": state, **params})
            assert back.status_code == 303
            assert back.headers["Location"] == f"hub://banking/consent?flow={flow['id']}"
        declined = (await http.get(f"{BASE}/banking/flows/{flow['id']}")).json()["flow"]
        assert declined["status"] == "declined"

        # Anything but "app" is ignored: the web path, as an old server would answer.
        other = await http.post(
            f"{BASE}/banking/connections",
            json={"bank": "Boursorama", "country": "FR", "return_to": "elsewhere"},
        )
        state = other.json()["flow"]["authorize_url"].split("state=")[1]
        back = await bare.get(CALLBACK_PATH, params={"state": state, "code": "ok"})
        assert back.headers["Location"].startswith("/lineup/settings/banking?flow=")


async def test_without_the_feature_every_route_is_not_found(hub):
    http, app = hub
    app.state.banking = None
    for method, path in (
        ("GET", "/banking"),
        ("GET", "/banking/banks?country=FR"),
        ("POST", "/banking/connections"),
        ("DELETE", "/banking/alerts/ba_00000000"),
    ):
        answer = await http.request(method, f"{BASE}{path}", json={} if method == "POST" else None)
        assert answer.status_code == 404 and answer.json()["code"] == "not_found", path
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://hub"
    ) as bare:
        assert (
            await bare.get(CALLBACK_PATH, params={"state": "x", "code": "y"})
        ).status_code == 404
