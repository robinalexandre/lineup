"""The bank connector's step-by-step setup (hub_banking.py, docs/hub-api.md §41): the server
makes its keys, serves the certificate and the redirect URL to register at Enable Banking,
and keeps the pasted application ID only once Enable Banking knows it. No network: Enable
Banking is a mock transport."""

import json

import httpx
import pytest
from cryptography import x509
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives import serialization
from fastapi.testclient import TestClient

from lineup_agent import hub_feature_settings, main
from lineup_agent.banking import certificate_of, new_private_key, read_private_key
from lineup_agent.config import get_settings
from lineup_agent.feature_settings import AppSettings
from tests import test_hub_features
from tests.test_hub_features import BASE

env = pytest.fixture(test_hub_features.env.__wrapped__, name="env")
app = pytest.fixture(test_hub_features.app.__wrapped__, name="app")

APP_ID = "0d4c6f6e-1b2a-4c3d-9e8f-123456789abc"
REDIRECT = "https://agent.example.com/v1/banking/callback"


@pytest.fixture(autouse=True)
def limits():
    for limiter in (hub_feature_settings.WRITES, hub_feature_settings.TESTS):
        limiter._hits.clear()


def enable_banking(app, answer: httpx.Response, seen: list[httpx.Request] | None = None):
    def handle(request: httpx.Request) -> httpx.Response:
        if seen is not None:
            seen.append(request)
        return answer

    app.app.state.banking_setup_http = httpx.AsyncClient(transport=httpx.MockTransport(handle))


def setup(app) -> dict:
    answer = app.get(f"{BASE}/features/banking/setup")
    assert answer.status_code == 200, answer.text
    return answer.json()["setup"]


def test_the_sheet_offers_the_guide_and_needs_no_key_by_hand(app):
    fields = app.get(f"{BASE}/features/banking/settings").json()["settings"]["fields"]
    guide = fields[0]
    assert guide["kind"] == "guide" and guide["target"] == "banking_setup"
    assert "value" not in guide and guide["from"] is None


def test_the_server_makes_its_keys_once_and_never_serves_the_private_one(app, env):
    before = setup(app)
    assert before["key_set"] is False and before["certificate"] is None
    assert before["redirect_url"] == REDIRECT
    assert before["console_url"].startswith("https://enablebanking.com/")
    assert before["running"] is False and before["app_id"] is None

    made = app.post(f"{BASE}/features/banking/setup/keys")
    assert made.status_code == 200, made.text
    after = made.json()["setup"]
    assert after["key_set"] is True and after["store_key_set"] is True
    assert "PRIVATE KEY" not in made.text
    certificate = x509.load_pem_x509_certificate(after["certificate"].encode())
    assert certificate.public_key().key_size == 4096

    # Kept with the secrets of the sheet, on one line, and read back as a PEM.
    kept = AppSettings(get_settings().hub_path)
    assert {"ENABLE_BANKING_PRIVATE_KEY", "BANKING_STORE_KEY", "BANKING_PROVIDER"} <= kept.keys()
    one_line = kept.secrets["enable_banking_private_key"]
    assert "\n" not in one_line and "enable_banking_private_key" not in kept.values
    pem = read_private_key(one_line)
    serialization.load_pem_private_key(pem.encode(), password=None)

    again = app.post(f"{BASE}/features/banking/setup/keys").json()["setup"]
    assert again["certificate"] == after["certificate"]
    assert setup(app)["certificate"] == after["certificate"]


def test_the_same_key_always_gives_the_same_certificate():
    pem = new_private_key()
    assert certificate_of(pem) == certificate_of(pem)


def test_an_application_enable_banking_knows_is_kept_with_what_it_says(app):
    app.post(f"{BASE}/features/banking/setup/keys")
    seen: list[httpx.Request] = []
    body = {
        "name": "Lineup",
        "environment": "PRODUCTION",
        "active": False,
        "redirect_urls": [REDIRECT + "/"],
    }
    enable_banking(app, httpx.Response(200, json=body), seen)
    answer = app.put(f"{BASE}/features/banking/setup", json={"app_id": APP_ID.upper()})
    assert answer.status_code == 200, answer.text
    assert answer.json()["application"] == {
        "name": "Lineup",
        "environment": "production",
        "active": False,
        "redirect_ok": True,
    }
    assert answer.json()["setup"]["app_id"] == APP_ID
    assert seen[0].url.path == "/application"
    header = seen[0].headers["Authorization"].removeprefix("Bearer ").split(".")[0]
    assert json.loads(_unb64(header))["kid"] == APP_ID

    # Every required setting is there: the feature can be turned on.
    feature = app.put(f"{BASE}/features/banking", json={"on": True})
    assert feature.status_code == 200, feature.text


def _unb64(text: str) -> bytes:
    import base64

    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def test_an_application_enable_banking_refuses_is_not_kept(app):
    app.post(f"{BASE}/features/banking/setup/keys")
    enable_banking(app, httpx.Response(401, json={"message": "Invalid JWT"}))
    refused = app.put(
        f"{BASE}/features/banking/setup", json={"app_id": APP_ID}, headers={"Accept-Language": "fr"}
    )
    assert refused.status_code == 422 and refused.json()["code"] == "app_rejected"
    assert setup(app)["app_id"] is None

    enable_banking(app, httpx.Response(503, text="down"))
    down = app.put(f"{BASE}/features/banking/setup", json={"app_id": APP_ID})
    assert down.status_code == 502 and down.json()["code"] == "upstream"


def test_the_redirect_url_missing_from_the_application_is_said(app):
    app.post(f"{BASE}/features/banking/setup/keys")
    body = {"environment": "SANDBOX", "active": True, "redirect_urls": ["https://else.example"]}
    enable_banking(app, httpx.Response(200, json=body))
    answer = app.put(f"{BASE}/features/banking/setup", json={"app_id": APP_ID}).json()[
        "application"
    ]
    assert answer["active"] is True and answer["redirect_ok"] is False


def test_a_bad_id_or_no_key_is_refused_before_calling_out(app):
    seen: list[httpx.Request] = []
    enable_banking(app, httpx.Response(200, json={}), seen)
    bad = app.put(f"{BASE}/features/banking/setup", json={"app_id": "not-an-id"})
    assert bad.status_code == 422 and bad.json()["field"] == "app_id"
    no_key = app.put(f"{BASE}/features/banking/setup", json={"app_id": APP_ID})
    assert no_key.status_code == 409 and no_key.json()["code"] == "no_key"
    assert seen == []


def test_a_key_set_in_env_is_kept(app, monkeypatch):
    pem = new_private_key()
    monkeypatch.setenv("ENABLE_BANKING_PRIVATE_KEY", pem.replace("\n", "\\n"))
    get_settings.cache_clear()
    with TestClient(main.app) as fresh:
        client = test_hub_features._app(fresh)
        made = client.post(f"{BASE}/features/banking/setup/keys").json()["setup"]
    assert made["certificate"] == certificate_of(pem)
    assert "ENABLE_BANKING_PRIVATE_KEY" not in AppSettings(get_settings().hub_path).keys()


def test_a_running_connector_is_listed_for_the_app(app, monkeypatch):
    """The app shows the Bank accounts screen only when GET /about lists ``banking``."""
    assert "banking" not in test_hub_features.about(app)
    monkeypatch.setenv("BANKING_PROVIDER", "enable_banking")
    monkeypatch.setenv("ENABLE_BANKING_APP_ID", APP_ID)
    monkeypatch.setenv("ENABLE_BANKING_PRIVATE_KEY", new_private_key().replace("\n", "\\n"))
    monkeypatch.setenv("BANKING_STORE_KEY", Fernet.generate_key().decode())
    get_settings.cache_clear()
    with TestClient(main.app) as fresh:
        client = test_hub_features._app(fresh)
        assert fresh.app.state.banking is not None
        assert "banking" in test_hub_features.about(client)
        assert client.get(f"{BASE}/banking").status_code == 200
