"""The diagnostic a user shares when stuck (scripts/diagnose.py): what it keeps to be useful,
and that no secret, token or mail content gets into it."""

import importlib.util
import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("diagnose", ROOT / "scripts" / "diagnose.py")
diagnose = importlib.util.module_from_spec(spec)
sys.modules["diagnose"] = diagnose
spec.loader.exec_module(diagnose)

API_KEY = "sk-ant-api03-Zq8vN2mXk4LpR7tYw1HcB9fJ3sDgUeA6"
OAUTH = "sk-ant-oat01-Hj4kL9mN2pQ7rS1tV5wX8yZ3aB6cD0eF"
BOT = "7012345678:AAHfakeTelegramBotTokenForTheTests_x9"
AGENT_TOKEN = "q2Vw8xY4zA1bC7dE3fG9hJ5kL0mN6pR2sT8uV4wX1yZ"
MAIL_PASSWORD = "abcd efgh ijkl mnop"
HA_TOKEN = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.c2lnbmF0dXJlLWZvci10ZXN0cw"
SETUP_CODE = "7KQ4M-XH2PT-9WRCA"
PAIRING = "QDR2S-ZQ73E"
SUBJECT = "Your invoice 4512 from the bakery"
BODY_LINE = "Dear Sam, please find attached the invoice for Saturday's order"

ENV = {
    "AGENT_API_TOKEN": AGENT_TOKEN,
    "LLM_PROVIDER": "anthropic",
    "LLM_API_KEY": API_KEY,
    "LLM_MODEL": "claude-sonnet-5-6",
    "ENGINE": "subscription",
    "CLAUDE_CODE_OAUTH_TOKEN": OAUTH,
    "TELEGRAM_BOT_TOKEN": BOT,
    "TELEGRAM_CHAT_IDS": "4242",
    "USER_NAME": "Sam",
    "HOME_CITY": "Springfield",
    "HOME_LATITUDE": "0.0",
    "HOME_LONGITUDE": "0.0",
    "AGENT_DOMAIN": "203.0.113.5",
    "PUBLIC_URL": "https://203.0.113.5",
    "HA_TOKEN": HA_TOKEN,
    "MAIL_ACCOUNTS": json.dumps(
        [
            {
                "name": "Home",
                "host": "imap.example.com",
                "username": "sam@example.com",
                "password": MAIL_PASSWORD,
            }
        ]
    ),
    "HUB_ENABLED": "true",
    "COMPOSE_FILE": "docker-compose.yml:compose/deploy.yml",
}

AGENT_LOG = f"""\
2026-12-08 10:34:56,680 INFO lineup_agent.main tools: get_weather, web_search, read_mail
2026-12-08 10:34:56,686 INFO lineup_agent.main off: calendar, drives
2026-12-08 10:35:01,000 INFO lineup_agent.mail_watch new message from bob@example.com subject "{SUBJECT}"
2026-12-08 10:35:01,100 INFO lineup_agent.agent read: {BODY_LINE}
2026-12-08 10:35:02,000 WARNING lineup_agent.mail login to imap.example.com as sam@example.com failed with password {MAIL_PASSWORD}
2026-12-08 10:35:03,000 ERROR lineup_agent.llm The model server answered 401 for key {API_KEY}
2026-12-08 10:35:03,500 ERROR httpx GET https://api.telegram.org/bot{BOT}/getUpdates?offset=5 failed
2026-12-08 10:35:04,000 WARNING lineup_agent.hub pairing code {PAIRING} tried from 198.51.100.23
2026-12-08 10:35:05,000 ERROR lineup_agent.ha Home Assistant refused Authorization: Bearer {HA_TOKEN}
2026-12-08 10:35:06,000 ERROR lineup_agent.subscription Claude Code failed: token {OAUTH} expired
2026-12-08 10:35:06,500 WARNING lineup_agent.chat Sam asked 'what did the bakery say about {SUBJECT}?'
Traceback (most recent call last):
  File "/app/src/lineup_agent/tools/mail.py", line 12, in fetch
ValueError: bad response "{SUBJECT}"
INFO:     172.18.0.4:50176 - "POST /v1/ask?token={AGENT_TOKEN} HTTP/1.1" 200 OK
"""
SETUP_LOG = f"setup: setup code: {SETUP_CODE}\nsetup: unlocked\n"


def make() -> str:
    return diagnose.bundle(
        env=ENV,
        sections={"Containers": "agent running Up 3 minutes (healthy)\ncaddy running Up"},
        logs={"agent": AGENT_LOG, "setup": SETUP_LOG},
        host=["system: Ubuntu 24.04.5 LTS", "MemTotal: 3900 MB"],
    )


def test_no_secret_token_or_mail_content_is_in_it():
    text = make()
    for secret in (
        API_KEY,
        OAUTH,
        BOT,
        BOT.split(":")[1],
        AGENT_TOKEN,
        MAIL_PASSWORD,
        HA_TOKEN,
        SETUP_CODE,
        PAIRING,
        SUBJECT,
        BODY_LINE,
        "invoice",
        "bakery",
        "sam@example.com",
        "bob@example.com",
        "Springfield",
        "203.0.113.5",
        "198.51.100.23",
        "offset=5",
    ):
        assert secret not in text, secret
    # Nothing long enough to be a key survives, whatever it is.
    assert not [w for w in text.split() if len(w) >= 24 and w.isalnum()]


def test_it_still_says_how_it_runs():
    text = make()
    assert "LLM_PROVIDER = anthropic" in text
    assert "LLM_MODEL = claude-sonnet-5-6" in text
    assert "LLM_API_KEY = (set)" in text and "USER_NAME = (set)" in text
    assert "HUB_ENABLED = true" in text
    assert "tools: get_weather, web_search, read_mail" in text
    assert "The model server answered 401" in text
    assert "ValueError" in text and "agent running Up 3 minutes (healthy)" in text
    assert "setup: unlocked" in text
    assert "system: Ubuntu 24.04.5 LTS" in text


@pytest.mark.parametrize(
    ("line", "gone"),
    [
        ("peer 2001:db8::7334 refused", "2001:db8::7334"),
        ("peer=2001:db8::7334,", "2001:db8::7334"),
        ("ip:fe80::1 down", "fe80::1"),
        ("id abc2001:db8::42 seen", "2001:db8::42"),
        ("full 2001:0db8:85a3:0000:0000:8a2e:0370:7334 up", "8a2e:0370:7334"),
        ("GET https://[2001:db8::9]:8443/health", "2001:db8::9"),
        ("bound 2001:db8:0:0:0:0:0:1:8443 now", "2001:db8:0:0:0:0:0:1"),
        ("via fe80::1%eth0 then", "fe80::1"),
        ("via fe80::abcd%en0.", "fe80::abcd"),
        ("loopback ::1 only", "::1"),
        ("listening on [::]:8000", "[::]"),
        ("mapped ::ffff:192.0.2.7 in", "192.0.2.7"),
        ("mapped ::ffff:c000:207 in", "c000:207"),
        ("odd 1:2:3:4:5 shape", "1:2:3:4:5"),
        ("device 3c:22:fb:12:34:56 joined", "3c:22:fb:12:34:56"),
    ],
)
def test_ipv6_and_hardware_addresses_go_in_every_form(line, gone):
    assert gone not in diagnose.clean_line(line, [])


def test_ports_after_an_address_stay():
    assert diagnose.clean_line("GET https://[2001:db8::9]:8443/x", []).endswith("]:8443/x")
    assert ":8443 now" in diagnose.clean_line("bound 2001:db8:0:0:0:0:0:1:8443 now", [])


@pytest.mark.parametrize(
    "kept",
    [
        "2026-12-08 17:44:20,968 WARNING lineup_agent.meals late",
        "2026-12-08T17:44:20.123+01:00 started",
        "took 0:00:05.123 to answer",
        "seen at 09:05 and 9:41:07",
    ],
)
def test_log_times_stay(kept):
    assert diagnose.clean_line(kept, []) == kept


def test_the_agents_log_keeps_its_times():
    assert "10:34:56,680 INFO lineup_agent.main tools" in make()


CADDY_LOG = "\n".join(
    "caddy-1  | " + json.dumps(entry)
    for entry in (
        {
            "level": "error",
            "ts": 1796751467.36,
            "logger": "tls.obtain",
            "msg": "will retry",
            "error": "[192.168.5.15] Obtain: subject '192.168.5.15' does not qualify for a public"
            " certificate",
            "attempt": 1,
            "retrying_in": 60,
        },
        {
            "level": "error",
            "ts": 1796751720.24,
            "logger": "tls.obtain",
            "msg": "could not get certificate from issuer",
            "identifier": "203.0.113.5",
            "issuer": "acme-v02.api.letsencrypt.org-directory",
            "error": 'HTTP 400 urn:ietf:params:acme:error:rejectedIdentifier - Cannot issue for "'
            f'203.0.113.5": forbidden by policy, account {AGENT_TOKEN}',
        },
        {
            "level": "info",
            "logger": "http.log.access",
            "msg": "handled request",
            "request": {"remote_ip": "198.51.100.23", "uri": f"/setup?code={SETUP_CODE}"},
        },
    )
)


def test_caddys_certificate_lines_stay_readable_without_an_address_or_secret():
    lines = diagnose.clean_log(CADDY_LOG, diagnose.secret_values(ENV))
    assert len(lines) == 2  # the access line is no certificate line, and says nothing useful
    first, second = lines
    assert first.startswith("caddy-1  | 2026-12-08 17:37:47 level=error logger=tls.obtain")
    assert "does not qualify for a public certificate attempt=1 retrying_in=60" in first
    assert "msg=could not get certificate from issuer" in second
    assert "issuer=acme-v02.api.letsencrypt.org-directory" in second
    assert "rejectedIdentifier" in second and "forbidden by policy" in second
    text = "\n".join(lines)
    for gone in ("192.168.5.15", "203.0.113.5", AGENT_TOKEN, SETUP_CODE, "198.51.100.23"):
        assert gone not in text, gone


def test_the_feature_list_is_read_from_the_hubs_own_table():
    from lineup_agent.hub_features import FEATURES

    assert diagnose.feature_settings() == {f.name: f.setting for f in FEATURES}


def test_the_features_say_which_source_won():
    settings = {
        "meals": "MEALS_ENABLED",
        "location": "LOCATION_ENABLED",
        "guides": "GUIDES_ENABLED",
        "requests": "HUB_CHAT, WAHA_URL or TELEGRAM_BOT_TOKEN",
        "kb": "KB_URL",
    }
    env = {"MEALS_ENABLED": "true", "GUIDES_ENABLED": "true", "TELEGRAM_BOT_TOKEN": BOT}
    lines = diagnose.features_lines(
        env, {"meals": False, "location": True}, ["chat", "guides", "location"], settings
    )
    assert lines == [
        "served now (GET /hub/v1/about): chat, guides, location",
        "app switches (features.json): 2, they win over .env",
        "meals: off, from features.json; .env: MEALS_ENABLED = true",
        "location: on, from features.json; .env: not set",
        "guides: from .env (GUIDES_ENABLED = true)",
        "requests: from .env (TELEGRAM_BOT_TOKEN = (set))",
        "left to the defaults: kb",
    ]
    assert "did not answer" in diagnose.features_lines(env, None, None, settings)[0]
    assert "not read" in diagnose.features_lines(env, None, None, settings)[1]
    assert "none made" in diagnose.features_lines(env, {}, [], settings)[1]


def test_a_server_report_shows_the_features_from_the_agents_container(tmp_path, monkeypatch):
    env = tmp_path / ".env"
    env.write_text("".join(f"{k}={v}\n" for k, v in {**ENV, "MEALS_ENABLED": "true"}.items()))
    about = {"assistant_name": "Nova", "features": ["chat", "guides"]}
    switches = {"meals": False, "updated_at": "2026-12-08T17:47:40Z", "updated_by": "d_1"}

    def run(*command, timeout=20):
        if command[:4] == ("docker", "compose", "exec", "-T"):
            return json.dumps(switches if "sh" in command else about)
        return ""

    monkeypatch.setattr(diagnose, "_run", run)
    monkeypatch.setattr(diagnose.os, "chdir", lambda path: None)
    text = diagnose.from_server(tmp_path, env, None)
    assert "served now (GET /hub/v1/about): chat, guides" in text
    assert "meals: off, from features.json; .env: MEALS_ENABLED = true" in text
    assert "Nova" not in text and "d_1" not in text


def test_what_it_read_or_was_told_is_left_out_entirely():
    text = make()
    assert "lineup_agent.mail_watch" not in text  # an INFO line about a message: dropped
    assert "lineup_agent.agent read" not in text


def test_without_env_it_says_so():
    text = diagnose.bundle(env={}, sections={}, logs={}, host=[])
    assert "(no .env: not set up yet)" in text


def test_a_whole_server_report_holds_no_secret_either(tmp_path, monkeypatch):
    env = tmp_path / ".env"
    env.write_text("".join(f"{k}={v}\n" for k, v in ENV.items()))
    status = tmp_path / "status"
    status.mkdir()
    (status / "apply.log").write_text(AGENT_LOG + SETUP_LOG)
    (status / "apply-status").write_text("failed\n")
    answers = {
        ("docker", "compose", "logs"): AGENT_LOG,
    }

    def run(*command, timeout=20):
        return answers.get(command[:3], "agent exited (1) Exited (1) 3 seconds ago")

    monkeypatch.setattr(diagnose, "_run", run)
    monkeypatch.setattr(diagnose.os, "chdir", lambda path: None)
    text = diagnose.from_server(tmp_path, env, status)
    for secret in (API_KEY, OAUTH, BOT, AGENT_TOKEN, MAIL_PASSWORD, HA_TOKEN, SETUP_CODE, SUBJECT):
        assert secret not in text, secret
    assert "## Log: setup page, apply-status" in text and "LLM_PROVIDER = anthropic" in text


def test_the_setup_page_offers_roots_diagnostic_to_its_session_only(tmp_path):
    web_spec = importlib.util.spec_from_file_location(
        "setup_web_diag", ROOT / "scripts" / "setup_web.py"
    )
    web = importlib.util.module_from_spec(web_spec)
    web_spec.loader.exec_module(web)
    status = tmp_path / "status"
    status.mkdir()
    setup = web.Setup(tmp_path / "state", address="203.0.113.5", status=status)
    code = setup.open()
    assert setup.diagnostic() is None
    (status / "diagnostic.txt").write_text(make())
    assert setup.diagnostic().startswith(b"Lineup diagnostic")
    server = web.serve(setup, "127.0.0.1", 0)
    import http.client
    import threading

    threading.Thread(target=server.serve_forever, daemon=True).start()
    port = server.server_address[1]
    try:

        def get(cookie=""):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
            conn.request("GET", "/setup/api/diagnostic", headers={"Cookie": cookie})
            response = conn.getresponse()
            return response.status, response.getheader("Content-Disposition"), response.read()

        assert get()[0] == 403  # no session, no diagnostic
        status_code, data = setup.unlock(code, "192.0.2.1")
        assert status_code == 200
        got, disposition, body = get(f"{web.COOKIE}={data['sid']}")
        assert got == 200 and "attachment" in disposition and body.startswith(b"Lineup diagnostic")
    finally:
        server.shutdown()
        server.server_close()


def test_the_helper_writes_it_for_root_or_the_page_only():
    helper = (ROOT / "deploy" / "lineup").read_text()
    assert "umask 077" in helper and "/root/lineup-diagnostic-" in helper
    page = helper[helper.index("diagnose_for_page() {") :].split("\n}\n")[0]
    assert 'chown "root:$PAGE_UID"' in page and "chmod 640" in page
    # Written before the page is told it failed, so the button finds it.
    failed = helper.index('echo failed >"$STATUS/apply-status"')
    assert "diagnose_for_page" in helper[failed - 80 : failed]


def test_a_long_log_keeps_its_last_lines():
    log = "\n".join(f"ERROR line {i}" for i in range(1000))
    lines = diagnose.clean_log(log, [])
    assert len(lines) == diagnose.MAX_LINES and lines[-1] == "ERROR line 999"
