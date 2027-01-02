"""Payments set up from the app (hub_payments_setup.py, docs/hub-api.md §45.1): the card's key
made once and never served, the validation code kept only after its first code, and never
replaced nor removed from the app once set."""

import time
from urllib.parse import parse_qs, urlsplit

import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient

from lineup_agent import hub_feature_settings, hub_payments_setup, main
from lineup_agent.config import get_settings
from lineup_agent.feature_settings import AppSettings, with_app_settings
from lineup_agent.home_devices import unlock_codes
from lineup_agent.hub_passkeys import STEP_UP_HEADER
from lineup_agent.tools.base import ToolError
from lineup_agent.tools.unlock_codes import MAX_WRONG_CODES, STEP_SECONDS, new_secret, totp
from tests import test_hub_features
from tests.test_hub_features import BASE, features
from tests.test_hub_passkeys import ORIGIN, bearer, enroll, pair_native, pair_web, step_up, web
from tests.test_payments import Shop, remote

env = pytest.fixture(test_hub_features.env.__wrapped__, name="env")
app = pytest.fixture(test_hub_features.app.__wrapped__, name="app")

SETUP = f"{BASE}/features/payments/setup"
BROWSER = {"BROWSER_CDP_HOST": "browser", "BROWSER_PUBLIC_URL": "https://browser.example.com"}


@pytest.fixture(autouse=True)
def limits():
    hub_feature_settings.WRITES._hits.clear()


def setup(client) -> dict:
    answer = client.get(SETUP)
    assert answer.status_code == 200, answer.text
    return answer.json()["setup"]


def kept() -> AppSettings:
    return AppSettings(get_settings().hub_path)


def now_code(secret: str) -> str:
    return totp(secret, int(time.time() // STEP_SECONDS))


def wrong_code(secret: str) -> str:
    step = int(time.time() // STEP_SECONDS)
    near = {totp(secret, s) for s in range(step - 3, step + 4)}
    return next(c for c in ("000000", "111111", "222222", "333333", *near) if c not in near)


def show(client) -> dict:
    answer = client.post(f"{SETUP}/code")
    assert answer.status_code == 200, answer.text
    return answer.json()["enrollment"]


def confirm(client, code: str):
    return client.put(f"{SETUP}/code", json={"code": code})


def with_env(monkeypatch, **values: str) -> TestClient:
    for name, value in values.items():
        monkeypatch.setenv(name, value)
    get_settings.cache_clear()
    return TestClient(main.app)


def test_the_sheet_is_a_guide_and_takes_no_secret(app):
    assert features(app)["payments"]["configure"]["configured"] is False
    sheet = app.get(f"{BASE}/features/payments/settings").json()["settings"]
    assert [(f["kind"], f["target"]) for f in sheet["fields"]] == [("guide", "payments_setup")]
    for key in ("PAYMENTS_KEY", "UNLOCK_TOTP_SECRET"):
        for body in ({"values": {key: new_secret()}}, {"remove": [key]}):
            refused = app.put(f"{BASE}/features/payments/settings", json=body)
            assert refused.status_code == 422 and refused.json()["field"] == key
    assert kept().keys() == set()


def test_the_key_is_made_once_and_never_served(app):
    assert setup(app)["key_set"] is False
    made = app.post(f"{SETUP}/key")
    assert made.status_code == 200 and made.json()["setup"]["key_set"] is True
    key = kept().secrets["payments_key"]
    Fernet(key.encode())
    assert key not in made.text and "payments_key" not in kept().values
    app.post(f"{SETUP}/key")
    assert kept().secrets["payments_key"] == key


def test_a_key_of_env_is_kept(env, monkeypatch):
    with with_env(monkeypatch, PAYMENTS_KEY=Fernet.generate_key().decode()) as fresh:
        client = test_hub_features._app(fresh)
        assert client.post(f"{SETUP}/key").json()["setup"]["key_set"] is True
    assert kept().keys() == set()


def test_the_code_is_kept_only_once_the_users_app_gave_it(app):
    shown = show(app)
    asked = parse_qs(urlsplit(shown["uri"]).query)
    assert shown["uri"].startswith("otpauth://totp/Lineup:") and asked["secret"] == [
        shown["secret"]
    ]
    assert len(shown["qr"]) == len(shown["qr"][0]) and set("".join(shown["qr"])) == {"0", "1"}
    assert setup(app)["code_set"] is False and kept().keys() == set()

    refused = confirm(app, wrong_code(shown["secret"]))
    assert refused.status_code == 403 and refused.json()["code"] == "proof_refused"
    assert kept().keys() == set()

    code = now_code(shown["secret"])
    done = confirm(app, code)
    assert done.status_code == 200 and done.json()["setup"]["code_set"] is True
    assert shown["secret"] not in done.text
    assert kept().secrets["unlock_totp_secret"] == shown["secret"]
    assert "unlock_totp_secret" not in kept().values

    # What the server starts with next asks for it, and the code just typed is spent.
    codes = unlock_codes(with_app_settings(get_settings()))
    codes.question("door")
    with pytest.raises(ToolError):
        codes.check(code, "door")


def test_another_secret_shown_makes_the_first_one_worthless(app):
    first, second = show(app), show(app)
    assert first["secret"] != second["secret"]
    assert confirm(app, now_code(first["secret"])).status_code == 403
    assert confirm(app, now_code(second["secret"])).status_code == 200


def test_a_secret_shown_too_long_ago_or_never_is_not_kept(app, monkeypatch):
    assert confirm(app, "123456").json()["code"] == "expired"
    shown = show(app)
    later = time.time() + hub_payments_setup.ENROLL_SECONDS + 1
    monkeypatch.setattr(hub_payments_setup.time, "time", lambda: later)
    assert confirm(app, totp(shown["secret"], int(later // STEP_SECONDS))).status_code == 409
    assert kept().keys() == set()


def test_a_code_set_up_is_never_replaced_from_the_app(app):
    other = app.app.state.hub_switches
    shown = show(app)
    assert confirm(app, now_code(shown["secret"])).status_code == 200
    again = app.post(f"{SETUP}/code")
    assert again.status_code == 409 and again.json()["code"] == "already_set"
    assert "secret" not in again.text
    assert confirm(app, now_code(shown["secret"])).json()["code"] == "already_set"
    assert other.env.unlock_totp_secret.get_secret_value() == shown["secret"]


@pytest.mark.parametrize("name", ["UNLOCK_TOTP_SECRET", "UNLOCK_PHRASE"])
def test_a_code_of_env_is_never_replaced_from_the_app(env, monkeypatch, name):
    value = new_secret() if name == "UNLOCK_TOTP_SECRET" else "a long secret phrase"
    with with_env(monkeypatch, **{name: value}) as fresh:
        client = test_hub_features._app(fresh)
        assert setup(client)["code_set"] is True
        assert client.post(f"{SETUP}/code").json()["code"] == "already_set"
        assert confirm(client, "123456").json()["code"] == "already_set"
    assert kept().keys() == set()


def test_a_secret_shown_before_another_device_set_one_is_refused(app):
    shown = show(app)
    held = app.app.state.hub_switches
    held.env = held.env.model_copy(update={"unlock_phrase": "set meanwhile"})
    assert confirm(app, now_code(shown["secret"])).json()["code"] == "already_set"


def both(client, headers: dict[str, str]) -> list[tuple[int, str]]:
    answers = [
        client.post(f"{SETUP}/code", headers=headers),
        client.put(f"{SETUP}/code", json={"code": "123456"}, headers=headers),
    ]
    assert all("secret" not in a.json() and "enrollment" not in a.json() for a in answers)
    return [(a.status_code, a.json()["code"]) for a in answers]


def test_an_app_paired_from_a_browser_never_sets_the_first_code(app):
    _, browser = pair_web(app)
    _, guest = pair_native(app, minter=browser)
    assert both(app, bearer(guest)) == [(403, "untrusted_pairing")] * 2
    assert kept().keys() == set()
    # The rest of the setup is not a proof: it stays open to it.
    assert app.post(f"{SETUP}/key", headers=bearer(guest)).status_code == 200


def test_a_browser_sets_the_first_code_only_after_a_passkey_check(env):
    with TestClient(main.app, base_url=ORIGIN) as fresh:
        client = test_hub_features._app(fresh)
        _, token = pair_web(client)
        assert both(client, web(token)) == [(403, "no_passkey")] * 2
        key = enroll(client, token)
        assert both(client, web(token)) == [(403, "passkey_required")] * 2
        checked = web(token, **{STEP_UP_HEADER: step_up(client, token, key)})
        shown = client.post(f"{SETUP}/code", headers=checked).json()["enrollment"]
        body = {"code": now_code(shown["secret"])}
        assert client.put(f"{SETUP}/code", json=body, headers=web(token)).status_code == 403
        assert client.put(f"{SETUP}/code", json=body, headers=checked).status_code == 200
        # Once one is set, no device changes it, trusted or not.
        assert both(client, checked) == both(client, web(token)) == [(409, "already_set")] * 2


def test_wrong_codes_in_a_row_block_for_a_while(app):
    shown = show(app)
    wrong = wrong_code(shown["secret"])
    answers = [confirm(app, wrong).status_code for _ in range(MAX_WRONG_CODES)]
    assert answers == [403] * (MAX_WRONG_CODES - 1) + [429]
    assert confirm(app, now_code(shown["secret"])).status_code == 429


def test_the_whole_setup_turns_payments_on_at_the_next_start(env, monkeypatch):
    with with_env(monkeypatch, **BROWSER) as fresh:
        client = test_hub_features._app(fresh)
        assert setup(client) | {"restart_available": None} == {
            "available": True,
            "browser_set": True,
            "key_set": False,
            "code_set": False,
            "running": False,
            "restart_available": None,
        }
        assert client.put(f"{BASE}/features/payments", json={"on": True}).status_code == 409
        client.post(f"{SETUP}/key")
        confirm(client, now_code(show(client)["secret"]))
        row = features(client)["payments"]
        assert row["configure"]["configured"] is True and row["switchable"] is True
        turned = client.put(f"{BASE}/features/payments", json={"on": True}).json()["feature"]
        assert turned["on"] is True and turned["restart_needed"] is True
        token = client.headers["Authorization"]
    browser = remote(env / "browser", Shop(), monkeypatch)
    monkeypatch.setattr(main, "build_browser", lambda *_: browser)
    with TestClient(main.app) as started:
        started.headers["Authorization"] = token
        assert setup(started)["running"] is True
        assert started.get(f"{BASE}/payments").json()["card"] is None


def test_without_a_remote_browser_the_setup_says_so(app):
    app.post(f"{SETUP}/key")
    confirm(app, now_code(show(app)["secret"]))
    assert setup(app)["browser_set"] is False
    assert features(app)["payments"]["switchable"] is False


def test_it_needs_a_paired_app(app):
    for method, path in (("GET", ""), ("POST", "/key"), ("POST", "/code"), ("PUT", "/code")):
        answer = app.request(method, SETUP + path, headers={"Authorization": "Bearer nope"})
        assert answer.status_code == 401
