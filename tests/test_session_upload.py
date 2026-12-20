"""The session uploader (clients/session_upload), against a fake Hub on localhost."""

from __future__ import annotations

import contextlib
import gzip
import importlib.util
import json
import os
import socket
import subprocess
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "clients" / "session_upload" / "session_upload.py"
_spec = importlib.util.spec_from_file_location("session_upload", SCRIPT)
assert _spec and _spec.loader
su = importlib.util.module_from_spec(_spec)
sys.modules["session_upload"] = su
_spec.loader.exec_module(su)

# Shaped as the Hub makes them (token_urlsafe: mixed case and digits).
TOKEN = "hub_" + "tK7" * 14 + "x"
SESSION = "3f2a9c1e-0000-4000-8000-000000000001"


# --- Fake Hub ----------------------------------------------------------------------------


class FakeHub:
    def __init__(self) -> None:
        self.offsets: dict[tuple[str, str], int] = {}
        self.messages: dict[tuple[str, str], dict[int, dict[str, Any]]] = {}
        self.sessions: dict[tuple[str, str], dict[str, Any]] = {}
        self.open: dict[str, list[str]] = {}
        self.states: dict[str, dict[str, str]] = {}
        self.requests: list[dict[str, Any]] = []
        self.failures: list[tuple[int, dict[str, Any]]] = []
        self.max_messages: int | None = None
        self.redirect_to: str | None = None
        self.html = False
        self.retry_after: str | None = None
        self.before_ingest: Any = None
        # PUT /sessions/usage; False plays a hub without the route (404).
        self.usage = True
        self.limits: list[dict[str, Any]] = []
        # POST /sessions/live; False plays a hub without the route (404).
        self.live_route = True
        self.live: list[dict[str, Any]] = []
        # PUT /sessions/status; False plays a hub without the route (404).
        self.status_route = True
        self.statuses: list[dict[str, Any]] = []
        hub = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args: Any) -> None:
                pass

            def _answer(self, status: int, body: dict[str, Any] | None = None) -> None:
                raw = json.dumps(body or {}).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                if hub.retry_after and status in (429, 503):
                    self.send_header("Retry-After", hub.retry_after)
                self.end_headers()
                self.wfile.write(raw)

            def _special(self) -> bool:
                if hub.redirect_to:
                    self.send_response(302)
                    self.send_header("Location", hub.redirect_to + self.path)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return True
                if hub.html:
                    raw = b"<html>a captive portal</html>"
                    self.send_response(200)
                    self.send_header("Content-Type", "text/html")
                    self.send_header("Content-Length", str(len(raw)))
                    self.end_headers()
                    self.wfile.write(raw)
                    return True
                return False

            def _handle(self) -> None:
                length = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(length) if length else b""
                if self.headers.get("Content-Encoding") == "gzip":
                    raw = gzip.decompress(raw)
                body = json.loads(raw) if raw else None
                hub.requests.append(
                    {
                        "method": self.command,
                        "path": self.path,
                        "headers": dict(self.headers),
                        "body": body,
                        "raw": raw,
                    }
                )
                if self._special():
                    return None
                if hub.failures:
                    status, payload = hub.failures.pop(0)
                    return self._answer(status, payload)
                if self.path == "/hub/v1/devices/pair" and self.command == "POST":
                    if body.get("code") != "GOODCODE12":
                        return self._answer(404, {"detail": "unknown code", "code": "not_found"})
                    device = {"id": "d_1", "name": body["name"], "kind": "uploader"}
                    return self._answer(201, {"device": device, "token": TOKEN})
                if self.headers.get("Authorization") != f"Bearer {TOKEN}":
                    return self._answer(401, {"detail": "bad token", "code": "unauthorized"})
                if self.path == "/hub/v1/devices/me":
                    return self._answer(200, {"device": {"id": "d_1", "name": "mac"}})
                if self.path == "/hub/v1/sessions/open" and self.command == "PUT":
                    hub.open[body["machine"]] = body["open"]
                    if "states" in body:
                        hub.states[body["machine"]] = body["states"]
                    return self._answer(200, {})
                if self.path.endswith("/progress") and self.command == "PUT":
                    return self._answer(200, {"phase": body.get("phase")})
                if self.path == "/hub/v1/sessions/ingest" and self.command == "POST":
                    return self._answer(*hub.ingest(body))
                if self.path == "/hub/v1/sessions/usage" and self.command == "PUT" and hub.usage:
                    hub.limits.append(body)
                    return self._answer(200, {"machine": body["machine"], "stored": True})
                if self.path == "/hub/v1/sessions/status" and self.command == "PUT":
                    if hub.status_route:
                        hub.statuses.append(body)
                        return self._answer(200, {"machine": body["machine"], "stored": True})
                if self.path == "/hub/v1/sessions/live" and self.command == "POST":
                    if hub.live_route:
                        hub.live.append(body)
                        return self._answer(200, {"machine": body["machine"], "stored": 1})
                return self._answer(404, {"detail": "no route", "code": "not_found"})

            do_GET = do_POST = do_PUT = _handle

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_address[1]}/hub/v1"
        threading.Thread(target=self.server.serve_forever, args=(0.02,), daemon=True).start()

    def ingest(self, body: dict[str, Any]) -> tuple[int, dict[str, Any]]:
        if self.before_ingest:
            override = self.before_ingest(body)
            if override:
                return override
        if self.max_messages is not None and len(body["messages"]) > self.max_messages:
            return 413, {"detail": "too many", "code": "too_large"}
        if not su.SESSION_ID.fullmatch(body["session"]["id"]):
            return 422, {"detail": "session.id", "code": "invalid"}
        key = (body["session"]["id"], body["session"]["stream"])
        if body.get("reset"):
            self.messages.pop(key, None)
            self.offsets[key] = 0
        offset = self.offsets.get(key, 0)
        if body["from_line"] > offset:
            return 409, {"detail": "gap", "code": "gap", "expected_from_line": offset}
        stored = self.messages.setdefault(key, {})
        for message in body["messages"]:
            stored[message["line"]] = message
        self.offsets[key] = max(offset, body["to_line"])
        self.sessions[key] = body["session"]
        return 200, {
            "session_id": key[0],
            "stream": key[1],
            "next_line": self.offsets[key],
            "stored": len(body["messages"]),
        }

    def ingests(self) -> list[dict[str, Any]]:
        return [r for r in self.requests if r["path"].endswith("/sessions/ingest")]


@pytest.fixture
def hub():
    server = FakeHub()
    yield server
    server.server.shutdown()


@pytest.fixture
def paths(tmp_path, monkeypatch):
    monkeypatch.delenv(su.URL_OVERRIDE, raising=False)
    monkeypatch.delenv("CLAUDE_DEV_ROOT", raising=False)
    found = su.Paths(
        claude=tmp_path / ".claude",
        home=tmp_path / ".claude" / "session-upload",
        sync=tmp_path / ".claude-sync",
    )
    found.projects.mkdir(parents=True)
    return found


@pytest.fixture
def paired(paths, hub):
    su.write_json(paths.config, {"url": hub.url, "machine": "mac"})
    su.write_private(paths.token, TOKEN + "\n")
    return paths


# --- Transcript lines --------------------------------------------------------------------

BASE = {
    "cwd": "/Users/x/dev/widgets",
    "gitBranch": "main",
    "entrypoint": "cli",
    "version": "2.1.0",
    "sessionId": SESSION,
}


def prompt(text: Any, n: int, **extra: Any) -> dict[str, Any]:
    return {
        **BASE,
        "type": "user",
        "uuid": f"u{n}",
        "timestamp": f"2026-11-26T14:00:{n:02d}.000Z",
        "message": {"role": "user", "content": text},
        "origin": {"kind": "human"},
        **extra,
    }


def text(said: str, n: int, message_id: str = "msg_1") -> dict[str, Any]:
    return {
        **BASE,
        "type": "assistant",
        "uuid": f"a{n}",
        "timestamp": f"2026-11-26T14:01:{n:02d}.000Z",
        "message": {"id": message_id, "content": [{"type": "text", "text": said}]},
    }


def tool(name: str, tool_input: dict[str, Any], n: int, message_id: str = "msg_1") -> dict:
    block = {"type": "tool_use", "id": f"toolu_{n}", "name": name, "input": tool_input}
    return {
        **BASE,
        "type": "assistant",
        "uuid": f"t{n}",
        "timestamp": "2026-11-26T14:02:00.000Z",
        "message": {"id": message_id, "content": [block]},
    }


def result(n: int, output: str, error: bool = False) -> dict[str, Any]:
    block = {"type": "tool_result", "tool_use_id": f"toolu_{n}", "content": output}
    if error:
        block["is_error"] = True
    return {
        **BASE,
        "type": "user",
        "uuid": f"r{n}",
        "timestamp": "2026-11-26T14:02:01.000Z",
        "message": {"role": "user", "content": [block]},
        "toolUseResult": {"stdout": output},
    }


def write_lines(path: Path, entries: list[Any], mode: str = "w") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open(mode, encoding="utf-8", newline="\n") as fh:
        for entry in entries:
            fh.write((entry if isinstance(entry, str) else json.dumps(entry)) + "\n")


def sid(name: str) -> str:
    """The session id a test transcript called `name` gets: a UUID, as Claude Code's."""
    return name if su.SESSION_ID.fullmatch(name) else str(uuid.uuid5(uuid.NAMESPACE_URL, name))


def stream_key(name: str = SESSION) -> str:
    return f"-Users-x-dev-widgets/{sid(name)}.jsonl"


def transcript(paths, name: str = SESSION) -> Path:
    return paths.projects / stream_key(name)


def conversation() -> list[dict[str, Any]]:
    return [
        prompt("run the tests again", 1),
        tool("Bash", {"command": "pytest -q", "description": "Run the test suite"}, 2),
        result(2, "SECRET OUTPUT 42 passed"),
        text("All green.", 4),
    ]


def one(entry: dict[str, Any], **kwargs: Any) -> dict[str, Any] | None:
    return su.convert(entry, 7, su.new_context(), {}, **kwargs)


# --- Redaction ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    "secret",
    [
        "sk-ant-api03-" + "a1B2" * 10,
        "sk-proj-" + "Zx9" * 10,
        "ghp_" + "A1b2C3d4" * 5,
        "github_pat_" + "11ABCDEFG0" * 4,
        "glpat-" + "x1Y2z3" * 4,
        "xoxb-1234567890-abcdefghij",
        "AKIAIOSFODNN7EXAMPLE",
        "AIza" + "S" * 35,
        "sk_live_" + "4eC39HqLyjWDarjtT1zdp7dc",
        "dp.st.prd." + "Q" * 40,
        "dp.pt." + "a1" * 22,
        TOKEN,
        "npm_" + "a" * 36,
        "hf_" + "b" * 34,
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
        "hooks.slack.com/services/T01ABCDEF/B01ABCDEF/abcdefghijklmnopqrstuvwx",
        "123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw",
        "xkeysib-" + "0a1b2c3d" * 8 + "-AbCdEfGh12345678",
        "SG.abcdefghijklmnopqrstuv.abcdefghijklmnopqrstuvwxyz0123456789abcdefg",
        "ya29.a0AfH6SMB" + "x1" * 20,
        "xapp-1-A0123BCDE45-1234567890123-" + "ab12" * 16,
        "AGE-SECRET-KEY-1" + "QZ7RL3J9" * 7 + "QZ",
        "pdl_live_apikey_01gtgztp8fmc1t2w3s4j_ABCDEFGHIJ",
        "pdl_sdbx_apikey_01gtgztp8fmc1t2w3s4j_ABCDEFGHIJ",
        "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",
    ],
)
def test_known_token_shapes_are_masked(secret):
    assert su.redact(f"here it is: {secret} ok") == "here it is: [secret] ok"


def test_private_key_blocks_are_masked_whole_and_when_cut():
    pem = (
        "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\nAAAA\n"
        "-----END OPENSSH PRIVATE KEY-----"
    )
    assert su.redact(f"key:\n{pem}\nafter") == "key:\n[secret]\nafter"
    assert su.redact("x -----BEGIN RSA PRIVATE KEY-----\nMIIEow") == "x [secret]"
    pgp = "-----BEGIN PGP PRIVATE KEY BLOCK-----\nlQ\n-----END PGP PRIVATE KEY BLOCK-----"
    assert su.redact(pgp) == "[secret]"


@pytest.mark.parametrize(
    ("before", "after"),
    [
        ("Authorization: Bearer abc.def.ghi123", "Authorization: Bearer [secret]"),
        ('-H "authorization: Basic dXNlcjpwYXNz"', '-H "authorization: Basic [secret]"'),
        ("curl -H 'X-Api-Key: 9f8e7d6c5b4a'", "curl -H 'X-Api-Key: [secret]'"),
        ("Cookie: session=abc123", "Cookie: [secret]"),
        ("use Bearer 0a1b2c3d4e5f6a7b", "use Bearer [secret]"),
        ("postgres://app:hunter2@db:5432/x", "postgres://app:[secret]@db:5432/x"),
        ("rtsp://682:s3cr3t@192.168.1.37:8554/ch1", "rtsp://682:[secret]@192.168.1.37:8554/ch1"),
        ("GITHUB_TOKEN=abc123def", "GITHUB_TOKEN=[secret]"),
        ("export DB_PASSWORD='hunter two'", "export DB_PASSWORD='[secret]'"),
        ('{"password": "hunter2", "user": "x"}', '{"password": "[secret]", "user": "x"}'),
        ("client_secret: 9a8b7c6d5e", "client_secret: [secret]"),
        ("AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG", "AWS_SECRET_ACCESS_KEY=[secret]"),
        ("STRIPE_API_KEY=whatever", "STRIPE_API_KEY=[secret]"),
        ("login --password hunter2 --user x", "login --password [secret] --user x"),
        ("tool --token=abc123", "tool --token=[secret]"),
        ("le mot de passe : Tr0ub4dor", "le mot de passe : [secret]"),
        # Every pair of a cookie header, up to the end of the line or the closing quote.
        (
            "curl -H 'Cookie: theme=dark; sessionid=9f8e7d6c5b4a3210ffee' https://x",
            "curl -H 'Cookie: [secret]' https://x",
        ),
        ("Set-Cookie: sid=abcdef0123456789; Path=/; HttpOnly", "Set-Cookie: [secret]"),
        ('{"cookie": "a=1; b=2"}', '{"cookie": "[secret]"}'),
        ("redis://:Sup3rS3cretPw@cache:6379/0", "redis://:[secret]@cache:6379/0"),
        # The secret word anywhere in the name.
        ("DB_PASSWORD_PROD=Hunter22", "DB_PASSWORD_PROD=[secret]"),
        ("GITHUB_TOKEN_2=abc123def", "GITHUB_TOKEN_2=[secret]"),
        ("API_TOKEN_STAGING: abc123def456", "API_TOKEN_STAGING: [secret]"),
        ("SECRET_KEY_BASE=0123456789abcdef", "SECRET_KEY_BASE=[secret]"),
        ("password1=hunter22", "password1=[secret]"),
        ("const accessToken = 'eyJabc'", "const accessToken = '[secret]'"),
        # Short suffixes.
        ("export DB_PASS=Sup3rS3cret99", "export DB_PASS=[secret]"),
        # A strong name that starts its line takes the rest of it: the value may hold spaces.
        ("MYSQL_PWD=Sup3rS3cret99 mysql -u root", "MYSQL_PWD=[secret]"),
        ("x MYSQL_PWD=Sup3rS3cret99 mysql -u root", "x MYSQL_PWD=[secret] mysql -u root"),
        (
            "AZURE_DEVOPS_EXT_PAT=abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrst",
            "AZURE_DEVOPS_EXT_PAT=[secret]",
        ),
        ("OPENAI_KEY=abcd1234efgh5678", "OPENAI_KEY=[secret]"),
        ("GIT_CRYPT_KEY=abcd1234efgh5678", "GIT_CRYPT_KEY=[secret]"),
        ("SENTRY_DSN=https://abc123@o1.ingest.sentry.io/1", "SENTRY_DSN=[secret]"),
        # Command-line credentials.
        ("curl -u jane:Passw0rd123 https://api.x", "curl -u jane:[secret] https://api.x"),
        ("curl --user jane:Passw0rd123 https://x", "curl --user jane:[secret] https://x"),
        ("docker login -u jane -p Sup3rS3cret99", "docker login -u jane -p [secret]"),
        ("sshpass -p 'Sup3rS3cret' ssh root@host", "sshpass -p '[secret]' ssh root@host"),
        ("mysql -u root -pSup3rS3cret99 app", "mysql -u root -p[secret] app"),
        # A YAML or prose value alone on its line, short or without a digit.
        ("password: hunter2", "password: [secret]"),
        ("secret: abcdefghijkl", "secret: [secret]"),
        ("db:\n  password: hunter2\n  user: x", "db:\n  password: [secret]\n  user: x"),
        # An assignment inside another one's value.
        ("env: DB_PASSWORD=hunter22", "env: DB_PASSWORD=[secret]"),
        # A long value is masked to the end of its run.
        ("SECRET=" + "A1" * 600 + " after", "SECRET=[secret] after"),
        # A token as the whole user part of a URL (Azure DevOps remotes).
        (
            "git clone https://" + "a1b2c3d4e5" * 5 + "zz@dev.azure.com/org/_git/repo",
            "git clone https://[secret]@dev.azure.com/org/_git/repo",
        ),
        # Perl, PHP and Ruby hashes; Apache, csh and Dockerfile environment lines.
        ("smtp_password => 'hunter2'", "smtp_password => '[secret]'"),
        ("'api_token' => \"hunter2\",", "'api_token' => \"[secret]\","),
        ("SetEnv DB_PASSWORD hunter2", "SetEnv DB_PASSWORD [secret]"),
        ("setenv API_TOKEN 'abc def'", "setenv API_TOKEN '[secret]'"),
        ("ENV DB_PASSWORD hunter2", "ENV DB_PASSWORD [secret]"),
        ("x-hub-signature-256: sha256=" + "ab12" * 16, "x-hub-signature-256: [secret]"),
    ],
)
def test_headers_urls_and_assignments_keep_their_names(before, after):
    assert su.redact(before) == after


def test_doppler_set_masks_values_but_keeps_names_and_flags():
    assert (
        su.redact("doppler secrets set HUE_URL=http://10.0.0.2 WAHA_KEY=abc -p my-agent -c prd")
        == "doppler secrets set HUE_URL=[secret] WAHA_KEY=[secret] -p my-agent -c prd"
    )
    assert (
        su.redact("doppler secrets set CAR_SPIN 1234 --project my-agent --silent")
        == "doppler secrets set CAR_SPIN [secret] --project my-agent --silent"
    )
    assert (
        su.redact('printf %s "$v" | doppler secrets set PIN -p my-agent -c prd <<< "$v"; echo')
        == 'printf %s "$v" | doppler secrets set PIN -p my-agent -c prd <<< "$v"; echo'
    )


@pytest.mark.parametrize(
    "harmless",
    [
        "max_tokens=4096 and token_count=12",
        "Bearer authentication is used here",
        "PWD=/Users/x/dev",
        'curl -H "Authorization: Bearer $GITHUB_TOKEN"',
        "GH_TOKEN: ${{ github.token }}",
        "password: PASSWORD,",
        "return {token: result};",
        'fetch(url, {"credentials": "include"})',
        "mot de passe oublié ? Clique ici",
        "The token: it expired yesterday",
        "API_KEY=<your key>",
        "SECRET_KEY=None",
        "A plain sentence with nothing to hide.",
        "input_tokens: 1234, output_tokens: 56",
        "tokenizer_path=/models/tok.json",
        "secrets: inherit",
        "the Cookie: header is missing",
        "docker run -u 1000:1000 -p 8080:80 image",
        "mysql -u root -p app",
        "git push -u origin main",
        "sorted(rows, key=len)",
        "primary_key=True",
        "sort_key: name",
        "bypass=1 compass=north keyboard=azerty",
        "x-api-key: $API_KEY",
        "const ok = tokens.filter(token => token.trim())",
        "pass => pass.length > 8",
        "git clone https://jane@github.com/x/y",
        "ENV PATH /usr/local/bin",
        "SetEnv DB_PASSWORD $DB_PASSWORD",
    ],
)
def test_ordinary_text_is_left_alone(harmless):
    assert su.redact(harmless) == harmless


@pytest.mark.parametrize(
    "shape",
    [
        "a." * 18_000,
        "ab-" * 12_000,
        ("QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo-_" * 1000)[:36_000],
        ".".join(["word"] * 7_000),
        "-".join(["abc123"] * 5_000),
        "keyboard=" * 4_000,
        "pass:" * 7_000,
        "pass:{{" * 5_000 + "}}",
        "http://x:y" * 3_600,
        "<system-reminder>" * 2_000,
    ],
)
def test_redaction_time_stays_linear_on_text_without_spaces(shape):
    # CPU time: on a loaded machine, wall-clock time says nothing of the rules.
    started = time.process_time()
    su.clean(shape)
    su.strip_framing(shape)
    assert time.process_time() - started < 0.5


_TAGS = "<command-name><command-args><bash-input>"


@pytest.mark.parametrize(
    "content",
    [
        "<command-name>" + "\n" * 2_200,
        "<command-name>" + " \n\t" * 12_000,
        "<command-args>" + "\n" * 36_000,
        "<bash-input>" + "\n" * 36_000,
        _TAGS * 900,
        "<command-name>" * 2_600,
        "<command-args>" * 2_600,
        "<bash-input>" * 3_000,
        [{"type": "text", "text": _TAGS * 900} for _ in range(16)],
        [{"type": "text", "text": "<command-name>" * 2_600} for _ in range(16)],
        [{"type": "text", "text": "<bash-input>" + "\n" * 36_000} for _ in range(16)],
        "x <system-reminder>" * 50_000,
        "<system-reminder " * 60_000,
        "<system-reminder " + "a" * 499 + "<" * 2_000,
    ],
)
def test_conversion_time_stays_linear(content):
    started = time.process_time()
    su.convert(prompt(content, 1), 1, su.new_context(), {})
    assert time.process_time() - started < 0.5


def test_assignment_stays_on_its_line():
    assert su.redact("mot de passe :\n```") == "mot de passe :\n```"


def test_clean_redacts_before_cutting():
    long_text = "a" * (su.MAX_TEXT - 5) + " sk-ant-" + "x" * 40
    cleaned = su.clean(long_text)
    assert len(cleaned) == su.MAX_TEXT
    assert "sk-ant" not in cleaned and "xxxx" not in cleaned
    assert su.clean("short") == "short"
    assert su.clean(None) == ""


def test_a_huge_paste_is_bounded_and_still_masked():
    huge = "-----BEGIN RSA PRIVATE KEY-----\n" + "A" * 2_000_000
    started = time.process_time()
    assert su.clean(huge) == "[secret]"
    assert time.process_time() - started < 2


# --- Line conversion ---------------------------------------------------------------------


def test_typed_prompt():
    message = one(prompt("run the tests again", 1))
    assert message == {
        "line": 7,
        "uuid": "u1",
        "ts": "2026-11-26T14:00:01.000Z",
        "role": "user",
        "kind": "prompt",
        "text": "run the tests again",
        "origin": "human",
    }


def test_prompt_with_text_blocks_counts_dropped_images():
    content = [
        {"type": "text", "text": "[Image #1]\nwhy?"},
        {"type": "image", "source": {"type": "base64", "data": "iVBORw0KGgo"}},
        {"type": "image", "source": {"type": "base64", "data": "iVBORw0KGgo"}},
    ]
    message = one(prompt(content, 1))
    assert message["text"] == "[Image #1]\nwhy?"
    assert message["images"] == 2
    assert "iVBOR" not in json.dumps(message)


def test_prompt_text_is_redacted():
    assert one(prompt("my key is sk-ant-" + "k" * 30, 1))["text"] == "my key is [secret]"


def test_slash_command_and_its_args():
    tags = (
        "<command-name>/review</command-name>\n<command-message>review</command-message>\n"
        "<command-args>142</command-args>"
    )
    message = one(prompt(tags, 1))
    assert (message["kind"], message["text"]) == ("command", "/review 142")
    bare = one(
        prompt("<command-message>mcp</command-message>\n<command-name>mcp</command-name>", 1)
    )
    assert bare["text"] == "/mcp"


def test_long_commands_are_shortened_not_lost():
    long_args = "review this " * 4_000
    tags = (
        "<command-name>/review</command-name>\n<command-message>review</command-message>\n"
        f"<command-args>{long_args}</command-args>"
    )
    message = one(prompt(tags, 1))
    assert message["kind"] == "command" and message["text"].startswith("/review review this")
    assert su.MAX_TEXT - 20 < len(message["text"]) <= su.MAX_TEXT
    shell = one(prompt("<bash-input>echo " + "a" * 40_000 + "</bash-input>", 1))
    # The run the bound cuts is dropped whole: half a token would slip past the patterns.
    assert shell["kind"] == "shell" and shell["text"].startswith("echo")
    cut = one(prompt("<bash-input>echo " + "a " * su.SCAN_LIMIT, 1))
    assert cut["kind"] == "shell" and len(cut["text"]) <= su.MAX_TEXT


@pytest.mark.parametrize(
    "typed",
    [
        "<command-name> is the tag Claude Code writes for a slash command, right?",
        "<bash-input> holds what after a ! in the prompt?",
        "<command-message>skill</command-message> why is there no name?",
    ],
)
def test_a_prompt_starting_with_a_command_tag_never_closed_is_kept(typed):
    message = one(prompt(typed, 1))
    assert (message["kind"], message["text"]) == ("prompt", typed)


def test_empty_command_tags_are_skipped():
    assert one(prompt("<command-name></command-name>", 1)) is None
    assert one(prompt("<bash-input>  </bash-input>", 1)) is None


def test_shell_input_is_kept_and_its_output_is_not():
    message = one(prompt("<bash-input>git status</bash-input>", 1))
    assert (message["kind"], message["text"]) == ("shell", "git status")
    assert (
        one(prompt("<bash-stdout>On branch main</bash-stdout><bash-stderr></bash-stderr>", 1))
        is None
    )
    assert one(prompt("<local-command-stdout>done</local-command-stdout>", 1)) is None


@pytest.mark.parametrize(
    "entry",
    [
        prompt(
            "<command-message>skill</command-message><command-name>/x</command-name>",
            1,
            isMeta=True,
        ),
        prompt("<local-command-caveat>Caveat: the messages below</local-command-caveat>", 1),
        prompt("<system-reminder>be careful</system-reminder>", 1),
        prompt("<task-notification><task-id>b1</task-id></task-notification>", 1),
        prompt("Task done", 1, origin={"kind": "task-notification"}),
        prompt("[Request interrupted by user]", 1),
        prompt([{"type": "text", "text": "[Request interrupted by user for tool use]"}], 1),
        prompt("   ", 1),
        prompt("peer said hi", 1, isMeta=True, origin={"kind": "peer"}),
    ],
)
def test_framing_is_skipped(entry):
    assert one(entry) is None


def test_compaction_summary_is_not_a_prompt():
    summary = "This session is being continued from a previous conversation…"
    assert one(prompt(summary, 1, isCompactSummary=True, isVisibleInTranscriptOnly=True)) is None
    assert one(prompt(summary, 1, isVisibleInTranscriptOnly=True)) is None


@pytest.mark.parametrize(
    ("typed", "sent"),
    [
        ("<div>hello</div> is not centred", "<div>hello</div> is not centred"),
        ("<app-root> does not render", "<app-root> does not render"),
        # Elements with attributes or mid-line are typed markup, not a wrapper.
        (
            '<app-header [title]="t"></app-header>\nwhy does this not render?',
            '<app-header [title]="t"></app-header>\nwhy does this not render?',
        ),
        (
            '<ng-container *ngIf="x">…</ng-container> is empty, fix it',
            '<ng-container *ngIf="x">…</ng-container> is empty, fix it',
        ),
        ("I have <router-outlet></router-outlet> twice", "I have <router-outlet></router-outlet>"),
    ],
)
def test_a_prompt_with_markup_keeps_it(typed, sent):
    message = one(prompt(typed, 1))
    assert message["kind"] == "prompt"
    assert message["text"].startswith(sent)


def test_an_element_that_opens_like_a_wrapper_is_dropped():
    # No attribute, at the start of its line: as Claude Code writes the ones it may add.
    typed = "why?\n<app-header>\n  leaked hunter22\n</app-header>\nfix it"
    assert one(prompt(typed, 1))["text"] == "why?\n\nfix it"


def test_framing_blocks_are_dropped_and_the_typed_ones_kept():
    content = [
        {"type": "text", "text": "<system-reminder>be careful</system-reminder>"},
        {"type": "text", "text": "<ide_opened_file>The user opened /x/y.ts</ide_opened_file>"},
        {"type": "text", "text": "<ide_selection>const a = 1</ide_selection>"},
        {"type": "text", "text": "fix the importer"},
    ]
    assert one(prompt(content, 1))["text"] == "fix the importer"
    inline = "fix it\n<system-reminder>be careful</system-reminder>"
    assert one(prompt(inline, 1))["text"] == "fix it"


def test_a_framing_tag_left_open_after_typed_text_is_kept():
    typed = "what does <system-reminder> mean in a transcript?"
    assert one(prompt(typed, 1))["text"] == typed


@pytest.mark.parametrize(
    ("tag", "size"),
    [("system-reminder", 60_000), ("local-command-stdout", 48_000), ("ide_selection", 200_000)],
)
def test_framing_longer_than_the_cut_is_still_dropped(tag, size):
    content = f"please fix the bug\n<{tag}>" + "REMINDER " * (size // 9) + f"</{tag}>"
    assert one(prompt(content, 1))["text"] == "please fix the bug"


def test_framing_left_open_in_a_block_past_the_scan_limit_takes_the_rest():
    content = "please fix it\n<system-reminder>" + "REMINDER " * (su.SCAN_LIMIT // 8)
    assert one(prompt(content, 1))["text"] == "please fix it"


def test_tool_result_carries_no_content():
    message = one(result(3, "PRIVATE OUTPUT\nline two", error=True))
    assert message == {
        "line": 7,
        "uuid": "r3",
        "ts": "2026-11-26T14:02:01.000Z",
        "role": "tool",
        "kind": "result",
        "tool_use_id": "toolu_3",
        "ok": False,
    }
    assert one(result(3, "fine"))["ok"] is True


def test_assistant_blocks_number_within_a_message():
    ctx, meta = su.new_context(), {}
    first = su.convert(tool("Read", {"file_path": "/x/a.py"}, 1, "msg_A"), 1, ctx, meta)
    thinking = {
        **text("", 2, "msg_A"),
        "message": {"id": "msg_A", "content": [{"type": "thinking", "thinking": "hmm"}]},
    }
    assert su.convert(thinking, 2, ctx, meta) is None
    second = su.convert(text("Done.", 3, "msg_A"), 3, ctx, meta)
    other = su.convert(text("Next.", 4, "msg_B"), 4, ctx, meta)
    assert (first["message_id"], first["block"]) == ("msg_A", 0)
    assert (second["kind"], second["block"], second["text"]) == ("text", 1, "Done.")
    assert (other["message_id"], other["block"]) == ("msg_B", 0)


@pytest.mark.parametrize(
    ("tool_input", "label"),
    [
        ({"description": "Run the suite", "command": "pytest"}, "Run the suite"),
        ({"file_path": "/repo/a.py", "content": "SECRET BODY"}, "/repo/a.py"),
        ({"command": "git status\ngit diff"}, "git status"),
        (
            {"command": "curl -H 'Authorization: Bearer abc123def456'"},
            "curl -H 'Authorization: Bearer [secret]'",
        ),
        ({"description": "x" * 300}, "x" * 119 + "…"),
        ({"other": 1}, None),
        ({"pattern": "def upload", "path": "/repo"}, "/repo"),
        ({"skill": "handoff"}, "handoff"),
        (
            {"url": "https://bucket.s3.amazonaws.com/a/b.pdf?X-Amz-Signature=ab12cd34&x=1#p"},
            "https://bucket.s3.amazonaws.com/a/b.pdf",
        ),
        ({"url": "https://jane:pw@example.com/x?sig=abc123"}, "https://example.com/x"),
    ],
)
def test_tool_label(tool_input, label):
    message = one(tool("Bash", tool_input, 1))
    assert message["kind"] == "tool"
    assert message["tool"] == {"id": "toolu_1", "name": "Bash", "label": label}
    assert "SECRET BODY" not in json.dumps(message)


def test_question_and_plan():
    asked = {"questions": [{"question": "Which one?", "options": [{"label": "A"}]}]}
    question = one(tool("AskUserQuestion", asked, 1))
    assert (question["kind"], question["text"], question["tool"]["name"]) == (
        "question",
        "Which one?",
        "AskUserQuestion",
    )
    plan = one(tool("ExitPlanMode", {"plan": "1. Do it"}, 2))
    assert (plan["kind"], plan["text"]) == ("plan", "1. Do it")


def test_markers():
    base = {**BASE, "type": "system", "uuid": "s", "timestamp": "t"}
    assert (
        one({**base, "subtype": "compact_boundary", "content": "Conversation compacted"})["kind"]
        == "compact"
    )
    turn = one({**base, "subtype": "turn_duration", "durationMs": 252000})
    assert (turn["role"], turn["kind"], turn["duration_ms"]) == ("marker", "turn", 252000)
    away = one({**base, "subtype": "away_summary", "content": "Tests pass; token=abc123"})
    assert away["text"] == "Tests pass; token=[secret]"
    assert one({**base, "subtype": "stop_hook_summary"}) is None
    assert one({**base, "subtype": "local_command", "content": "<command-name>/x"}) is None


@pytest.mark.parametrize(
    "line",
    [
        json.dumps(tool("AskUserQuestion", {"questions": 5}, 1)),
        json.dumps(tool("AskUserQuestion", {"questions": "Which?"}, 1)),
        '{"type": "system", "subtype": "turn_duration", "durationMs": 1e400}',
        '{"type": "system", "subtype": "turn_duration", "durationMs": NaN}',
        '{"type": "system", "subtype": "turn_duration", "durationMs": -5}',
        '{"type": "pr-link", "prNumber": 3, "prRepository": "a/b"}',
        "[" * 100_000,
    ],
)
def test_odd_lines_never_raise(line):
    meta = {"prs": "not a list"}
    message = su.convert(su.parse(line.encode()), 1, su.new_context(), meta)
    assert message is None or message["kind"] == "question"


def test_lone_surrogates_are_replaced():
    raw = json.dumps({"type": "last-prompt", "lastPrompt": "fix it \ud83d"}).encode()
    meta: dict[str, Any] = {}
    su.convert(su.parse(raw), 1, su.new_context(), meta)
    assert meta["last_prompt"] == "fix it �"
    message = su.convert(su.parse(json.dumps(prompt("why \udc00?", 1)).encode()), 1, {}, {})
    assert message["text"] == "why �?"
    assert su.parse(json.dumps({"x": "😀"}).encode()) == {"x": "😀"}


def test_session_facts_fold_into_meta():
    ctx, meta = su.new_context(), {}
    lines = [
        {"type": "ai-title", "aiTitle": "fix-importer"},
        {"type": "custom-title", "customTitle": "Fix the importer"},
        {"type": "ai-title", "aiTitle": "later-ai-title"},
        {"type": "last-prompt", "lastPrompt": "run   it\n" + "z" * 300},
        {"type": "pr-link", "prNumber": 12, "prUrl": "u", "prRepository": "acme/widgets"},
        {"type": "pr-link", "prNumber": 12, "prUrl": "u", "prRepository": "acme/widgets"},
        {"type": "file-history-snapshot"},
        {**BASE, "type": "attachment", "gitBranch": "feat/x", "version": "2.2.0"},
    ]
    for n, entry in enumerate(lines, 1):
        assert su.convert(entry, n, ctx, meta) is None
    assert (meta["custom_title"], meta["ai_title"]) == ("Fix the importer", "later-ai-title")
    fields = su._title_fields(meta)
    assert (fields["title"], fields["title_source"]) == ("Fix the importer", "custom")
    assert meta["last_prompt"].startswith("run it z") and len(meta["last_prompt"]) == 140
    assert meta["prs"] == [{"repo": "acme/widgets", "number": 12, "url": "u"}]
    assert (meta["branch"], meta["version"], meta["cwd"]) == ("feat/x", "2.2.0", BASE["cwd"])


def test_every_branch_the_session_was_on_is_sent_latest_last(monkeypatch):
    monkeypatch.delenv("CLAUDE_DEV_ROOT", raising=False)
    ctx, meta = su.new_context(), {}
    names = ["main", "fix/a", "fix/a", "HEAD", "feat/b", "main"]
    for n, name in enumerate(names, 1):
        su.convert({**BASE, "type": "attachment", "gitBranch": name}, n, ctx, meta)
    assert meta["branches"] == ["fix/a", "feat/b", "main"]
    for n in range(40):
        su.convert({**BASE, "type": "attachment", "gitBranch": f"b{n}"}, 10 + n, ctx, meta)
    assert len(meta["branches"]) == su.MAX_BRANCHES and meta["branches"][-1] == "b39"
    source = su.Source(Path("x"), "k", SESSION, "main")
    token = "ghp_" + "a1B2" * 9
    sent = su.session_payload(source, {"branches": ["fix/a", token, "HEAD", 3, "feat/b"]})
    assert sent["branches"] == ["fix/a", "[secret]", "feat/b"]
    assert su.session_payload(source, {})["branches"] == []


def test_origin_and_scripted_hint():
    ctx, meta = su.new_context(), {}
    first = su.convert(prompt("hello", 1, origin={"kind": "plugin", "name": "x"}), 1, ctx, meta)
    assert first["origin"] == "system" and meta["scripted_hint"] is True
    su.convert(prompt("typed later", 2), 2, ctx, meta)
    assert meta["scripted_hint"] is True
    ctx, meta = su.new_context(), {"entrypoint": "sdk-py"}
    entry = prompt("from a script", 1)
    entry.pop("origin")
    entry["entrypoint"] = "sdk-py"
    assert su.convert(entry, 1, ctx, meta)["origin"] == "sdk"
    assert one(prompt("task from the parent", 1), sidechain=True)["origin"] == "system"
    human = su.new_context(), {}
    su.convert(prompt("hi", 1), 1, *human)
    assert human[1]["scripted_hint"] is False


@pytest.mark.parametrize("junk", [None, 3, "text", [], {"type": "queue-operation"}])
def test_unknown_lines_are_skipped(junk):
    assert one(junk) is None


# --- Repo, worktree, Windows paths -------------------------------------------------------


@pytest.mark.parametrize(
    ("cwd", "expected"),
    [
        ("/Users/x/dev/widgets", ("widgets", None)),
        ("/Users/x/dev/widgets/src/app", ("widgets", None)),
        (
            "/Users/x/dev/lineup/.claude/worktrees/hub-app",
            ("lineup", "hub-app"),
        ),
        (r"C:\Users\x\dev\widgets", ("widgets", None)),
        (r"C:\Users\x\dev\widgets\.claude\worktrees\feature-wt", ("widgets", "feature-wt")),
        ("/Users/x/dev/myrepo/.claude/worktrees/x", ("myrepo", "x")),
        # A runner's worktree of a repo that sits deeper than the first folder under dev.
        (
            "/Users/x/dev/lineup-live/root/work/lineup-sandbox/.claude/worktrees/lineup-fix-1-add",
            ("lineup-sandbox", "lineup-fix-1-add"),
        ),
        (
            r"D:\code\clients\acme\widgets\.claude\worktrees\lineup-fix",
            ("widgets", "lineup-fix"),
        ),
        ("/srv/work/widgets/.claude/worktrees/lineup-main/src", ("widgets", "lineup-main")),
        ("C:/Users/x/dev/widgets", ("widgets", None)),
        ("/c/Users/x/dev/widgets", ("widgets", None)),
        ("/Users/x/dev/app/packages/dev/tool", ("app", None)),
        ("/private/tmp/scratchpad", ("scratchpad", None)),
        ("", (None, None)),
    ],
)
def test_repo_of(cwd, expected):
    assert su.repo_of(cwd) == expected


def test_repo_of_follows_the_dev_root_name():
    assert su.repo_of(r"D:\code\widgets", r"D:\code") == ("widgets", None)


def test_session_payload_for_main_and_agent_streams(monkeypatch):
    monkeypatch.delenv("CLAUDE_DEV_ROOT", raising=False)
    source = su.Source(Path("x"), "k", SESSION, "main")
    meta = {"cwd": r"C:\Users\x\dev\widgets", "branch": "HEAD", "entrypoint": "cli"}
    payload = su.session_payload(source, meta)
    assert payload["repo"] == "widgets" and payload["branch"] is None
    assert payload["cwd"] == r"C:\Users\x\dev\widgets"
    assert payload["parent_id"] is None and payload["prs"] == []
    agent = su.Source(Path("x"), "k", SESSION, "agent-ab12", {"type": "Explore"})
    assert su.session_payload(agent, {})["parent_id"] == SESSION


def test_discover_finds_sub_agents_with_their_meta(paths):
    main = transcript(paths)
    write_lines(main, [prompt("hi", 1)])
    agents = main.with_suffix("") / "subagents"
    write_lines(agents / "agent-ab12.jsonl", [prompt("task", 1)])
    (agents / "agent-ab12.meta.json").write_text(
        json.dumps({"agentType": "Explore", "description": "Find it", "toolUseId": "toolu_9"})
    )
    write_lines(agents / "workflows" / "wf_1" / "agent-cd34.jsonl", [prompt("task", 1)])
    found = {s.stream: s for s in su.discover(paths.projects)}
    assert set(found) == {"main", "agent-ab12", "agent-cd34"}
    assert all(s.session_id == SESSION for s in found.values())
    assert found["agent-ab12"].agent == {
        "type": "Explore",
        "description": "Find it",
        "tool_use_id": "toolu_9",
    }
    assert found["agent-cd34"].agent is None
    assert "\\" not in found["agent-cd34"].key


def test_discover_skips_what_the_hub_would_refuse_as_a_session_id(paths):
    folder = paths.projects / "-Users-x-dev-widgets"
    write_lines(transcript(paths), [prompt("hi", 1)])
    write_lines(folder / "agent-ab12.jsonl", [prompt("old layout", 1)])
    write_lines(folder / "notes.jsonl", [prompt("stray", 1)])
    write_lines(folder / "3F2A9C1E-0000-4000-8000-000000000002.jsonl", [prompt("upper", 1)])
    write_lines(folder / "notes" / "subagents" / "agent-cd34.jsonl", [prompt("task", 1)])
    assert [(s.session_id, s.stream) for s in su.discover(paths.projects)] == [(SESSION, "main")]


def test_the_uploader_and_the_hub_take_the_same_session_ids():
    from lineup_agent import hub_sessions

    assert su.SESSION_ID.pattern == hub_sessions._INGEST_SESSION_ID.pattern


# --- Upload against the fake Hub ---------------------------------------------------------


def test_first_upload_sends_everything_gzipped_without_tool_output(paired, hub):
    write_lines(transcript(paired), conversation())
    summary = su.upload(paired, budget=5)
    assert summary["ok"] and summary["messages"] == 4
    (request,) = hub.ingests()
    assert request["headers"]["Content-Encoding"] == "gzip"
    assert request["headers"]["Authorization"] == f"Bearer {TOKEN}"
    body = request["body"]
    assert (body["machine"], body["from_line"], body["to_line"]) == ("mac", 0, 4)
    assert [m["line"] for m in body["messages"]] == [1, 2, 3, 4]
    assert body["session"]["repo"] == "widgets" and body["session"]["stream"] == "main"
    assert b"SECRET OUTPUT" not in request["raw"]
    state = su.read_json(paired.state, {})
    record = state["streams"][f"-Users-x-dev-widgets/{SESSION}.jsonl"]
    assert record["line"] == 4 and record["sent"] is True
    assert record["byte"] == transcript(paired).stat().st_size


def test_next_upload_sends_only_the_new_lines(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    write_lines(path, [prompt("and now?", 5), text("Now done.", 6, "msg_2")], mode="a")
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert (body["from_line"], body["to_line"]) == (4, 6)
    assert [m["line"] for m in body["messages"]] == [5, 6]
    su.upload(paired, budget=5)
    assert len(hub.ingests()) == 2


def test_a_line_still_being_written_waits(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    with path.open("a") as fh:
        fh.write(json.dumps(prompt("half", 5))[:30])
    su.upload(paired, budget=5)
    assert hub.ingests()[-1]["body"]["to_line"] == 4
    with path.open("a") as fh:
        fh.write(json.dumps(prompt("half", 5))[30:] + "\n")
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert (body["from_line"], body["to_line"], body["messages"][0]["text"]) == (4, 5, "half")


def test_unreadable_lines_still_count(paired, hub):
    write_lines(transcript(paired), [prompt("a", 1), "{not json", prompt("b", 3)])
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert body["to_line"] == 3 and [m["line"] for m in body["messages"]] == [1, 3]


def test_gap_answer_resends_from_the_expected_line(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    hub.offsets.clear()
    hub.messages.clear()
    write_lines(path, [text("More.", 5, "msg_1")], mode="a")
    su.upload(paired, budget=5)
    first, second = hub.ingests()[-2:]
    assert first["body"]["from_line"] == 4
    assert (second["body"]["from_line"], second["body"]["to_line"]) == (0, 5)
    assert sorted(hub.messages[(SESSION, "main")]) == [1, 2, 3, 4, 5]
    # Block numbering is rebuilt from the start of the file, not lost.
    assert hub.messages[(SESSION, "main")][5]["block"] == 2


def test_gap_halfway_resends_only_the_missing_part(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    hub.offsets[(SESSION, "main")] = 2
    write_lines(path, [text("More.", 5)], mode="a")
    su.upload(paired, budget=5)
    retry = hub.ingests()[-1]["body"]
    assert (retry["from_line"], retry["to_line"]) == (2, 5)
    assert [m["line"] for m in retry["messages"]] == [3, 4, 5]


def test_truncated_transcript_is_sent_again_with_reset(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    write_lines(path, [prompt("rewritten", 1)])
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert body["reset"] is True and (body["from_line"], body["to_line"]) == (0, 1)
    assert list(hub.messages[(SESSION, "main")]) == [1]


def test_rewritten_transcript_with_a_new_head_is_reset(paired, hub):
    path = transcript(paired)
    write_lines(path, [prompt("one", 1)])
    su.upload(paired, budget=5)
    write_lines(path, [prompt("two", 1), prompt("three", 2)])
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert body["reset"] is True and [m["text"] for m in body["messages"]] == ["two", "three"]


def test_a_transcript_without_messages_is_not_sent_until_it_has_one(paired, hub):
    path = transcript(paired)
    write_lines(
        path, [{"type": "file-history-snapshot"}, {"type": "custom-title", "customTitle": "Tidy"}]
    )
    su.upload(paired, budget=5)
    assert hub.ingests() == []
    write_lines(path, [prompt("hello", 3)], mode="a")
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert (body["from_line"], body["to_line"]) == (0, 3)
    assert body["session"]["title"] == "Tidy" and body["session"]["title_source"] == "custom"
    assert body["session"]["titles"] == {"custom": "Tidy", "ai": None, "agent": None}


def test_title_change_alone_updates_the_session(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    write_lines(path, [{"type": "custom-title", "customTitle": "New name"}], mode="a")
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert body["messages"] == [] and body["session"]["title"] == "New name"


def test_sub_agent_stream_is_sent_with_its_agent(paired, hub):
    main = transcript(paired)
    write_lines(main, conversation())
    agents = main.with_suffix("") / "subagents"
    write_lines(agents / "agent-ab12.jsonl", [prompt("look for x", 1, isSidechain=True)])
    (agents / "agent-ab12.meta.json").write_text(
        json.dumps({"agentType": "Explore", "description": "Find x", "toolUseId": "toolu_2"})
    )
    su.upload(paired, budget=5)
    session = hub.sessions[(SESSION, "agent-ab12")]
    assert session["parent_id"] == SESSION
    assert session["agent"] == {
        "type": "Explore",
        "description": "Find x",
        "tool_use_id": "toolu_2",
    }
    assert hub.messages[(SESSION, "agent-ab12")][1]["origin"] == "system"


def test_too_large_halves_the_batch(paired, hub):
    write_lines(transcript(paired), [prompt(f"p{n}", n) for n in range(1, 11)])
    hub.max_messages = 3
    summary = su.upload(paired, budget=5)
    assert summary["ok"] and summary["messages"] == 10
    assert sorted(hub.messages[(SESSION, "main")]) == list(range(1, 11))


def test_big_transcripts_go_in_several_requests(paired, hub, monkeypatch):
    monkeypatch.setattr(su, "MAX_BATCH_MESSAGES", 4)
    write_lines(transcript(paired), [prompt(f"p{n}", n) for n in range(1, 11)])
    su.upload(paired, budget=5)
    ranges = [(r["body"]["from_line"], r["body"]["to_line"]) for r in hub.ingests()]
    assert ranges == [(0, 4), (4, 8), (8, 10)]


def test_a_run_cut_short_keeps_what_the_hub_took(paired, hub, monkeypatch):
    monkeypatch.setattr(su, "MAX_BATCH_MESSAGES", 4)
    path = transcript(paired)
    write_lines(path, [prompt(f"p{n}", n) for n in range(1, 11)])
    hub.failures[:] = []
    original = hub.ingest

    def flaky(body):
        if body["from_line"] == 4:
            return 401, {"detail": "revoked", "code": "unauthorized"}
        return original(body)

    hub.ingest = flaky
    assert su.upload(paired, budget=5)["ok"] is False
    record = su.read_json(paired.state, {})["streams"][f"-Users-x-dev-widgets/{SESSION}.jsonl"]
    assert record["line"] == 4 and record["head"]
    hub.ingest = original
    su.upload(paired, budget=5)
    ranges = [(r["body"]["from_line"], r["body"]["to_line"]) for r in hub.ingests()]
    assert ranges[-2:] == [(4, 8), (8, 10)]
    assert not any(r["body"].get("reset") for r in hub.ingests())


def test_refused_token_stops_and_is_logged(paired, hub):
    write_lines(transcript(paired), conversation())
    write_lines(transcript(paired, "other-session"), conversation())
    hub.failures.append((401, {"detail": "revoked", "code": "unauthorized"}))
    summary = su.upload(paired, budget=5)
    assert summary["ok"] is False and "token refused" in summary["error"]
    assert len(hub.ingests()) == 1
    assert "token refused" in paired.log.read_text()
    assert su.read_json(paired.state, {})["streams"] == {}


def test_hub_down_keeps_offsets_and_exits_zero(paths, monkeypatch):
    su.write_json(paths.config, {"url": "http://127.0.0.1:9/hub/v1", "machine": "mac"})
    su.write_private(paths.token, TOKEN)
    write_lines(transcript(paths), conversation())
    assert su.main(["upload", "--budget", "2"], paths=paths) == 0
    state = su.read_json(paths.state, {})
    assert state["streams"] == {} and "unreachable" in state["last_error"]["message"]


def test_a_stream_the_hub_refuses_does_not_stop_the_others(paired, hub):
    write_lines(transcript(paired, "a-session"), conversation())
    write_lines(transcript(paired, "b-session"), conversation())
    hub.failures.append((422, {"detail": "bad", "code": "invalid"}))
    summary = su.upload(paired, budget=5)
    assert len(hub.messages) == 1 and summary["error"]
    assert paired.log.read_text().count("422") == 1


def test_a_stream_refused_three_times_waits_a_day(paired, hub):
    write_lines(transcript(paired), conversation())
    for _ in range(3):
        hub.failures.append((422, {"detail": "bad", "code": "invalid"}))
        su.upload(paired, budget=5)
    assert len(hub.ingests()) == 3
    su.upload(paired, budget=5)
    assert len(hub.ingests()) == 3
    assert "1 refused by the hub" in su.render_status(su.status(paired))
    key = f"-Users-x-dev-widgets/{SESSION}.jsonl"
    state = su.read_json(paired.state, {})
    state["streams"][key]["failed_at"] = time.time() - 2 * 86400
    su.write_json(paired.state, state)
    su.upload(paired, budget=5)
    assert len(hub.ingests()) == 4 and hub.messages[(SESSION, "main")]
    assert "failures" not in su.read_json(paired.state, {})["streams"][key]


def test_lone_surrogates_are_sent_and_the_state_is_saved(paired, hub):
    path = transcript(paired)
    path.parent.mkdir(parents=True)
    path.write_text(
        json.dumps({"type": "custom-title", "customTitle": "Fix \ud83d"})
        + "\n"
        + json.dumps({"type": "last-prompt", "lastPrompt": "fix it \ud83d"})
        + "\n"
        + json.dumps(prompt("fix it \ud83d", 3))
        + "\n",
        encoding="ascii",
    )
    assert su.upload(paired, budget=5)["ok"] is True
    body = hub.ingests()[-1]["body"]
    assert body["messages"][0]["text"] == "fix it �"
    assert body["session"]["last_prompt"] == "fix it �"
    record = su.read_json(paired.state, {})["streams"][f"-Users-x-dev-widgets/{SESSION}.jsonl"]
    assert record["line"] == 3 and record["meta"]["custom_title"] == "Fix �"
    paired.state.read_text(encoding="ascii")


def test_a_transcript_that_raises_does_not_stop_the_others(paired, hub, monkeypatch, capsys):
    write_lines(transcript(paired, "bad-session"), conversation())
    write_lines(transcript(paired, "good-session"), conversation())
    os.utime(transcript(paired, "good-session"), (time.time() - 60, time.time() - 60))
    original = su.session_payload

    def payload(source, meta):
        if source.session_id == sid("bad-session"):
            raise TypeError("odd line")
        return original(source, meta)

    monkeypatch.setattr(su, "session_payload", payload)
    for _ in range(3):
        summary = su.upload(paired, budget=5)
        assert "unexpected TypeError: odd line" in summary["error"]
    assert [r["body"]["session"]["id"] for r in hub.ingests()] == [sid("good-session")]
    key = stream_key("bad-session")
    assert su.read_json(paired.state, {})["streams"][key]["failures"] == 3
    assert su.upload(paired, budget=5)["ok"] is True
    report = su.status(paired)
    assert report["refused"] == 1 and report["last_error"]["message"].startswith(key)
    write_lines(transcript(paired, "bad-session"), [prompt("more", 5)], mode="a")
    su.write_json(paired.state, {})
    assert su.main(["backfill", "--days", "1"], paths=paired) == 1
    err = capsys.readouterr().err
    assert "Error: " in err and "Traceback" not in err


def test_backfill_explains_an_unexpected_error(paired, monkeypatch, capsys):
    def broken(projects):
        raise RuntimeError("disk on fire")

    monkeypatch.setattr(su, "discover", broken)
    assert su.main(["backfill", "--days", "1"], paths=paired) == 1
    assert "Unexpected error: disk on fire" in capsys.readouterr().err


def test_a_stream_the_watchdog_stopped_on_goes_last_and_counts(paired, hub):
    write_lines(transcript(paired, "stuck"), conversation())
    write_lines(transcript(paired, "other"), conversation())
    os.utime(transcript(paired, "other"), (time.time() - 60, time.time() - 60))
    key = stream_key("stuck")
    paired.running.write_text(json.dumps({"key": key}))
    su.upload(paired, budget=5)
    assert [r["body"]["session"]["id"] for r in hub.ingests()] == [sid("other"), sid("stuck")]
    assert not paired.running.exists()
    assert "the last run was stopped on it" in paired.log.read_text()


def test_a_hook_run_marks_the_stream_it_works_on(paired, hub):
    write_lines(transcript(paired), conversation())
    seen = []
    hub.before_ingest = lambda body: seen.append(su.read_json(paired.running, None))
    su.upload(paired, budget=5)
    assert seen == [{"key": f"-Users-x-dev-widgets/{SESSION}.jsonl"}]
    assert not paired.running.exists()
    hub.before_ingest = lambda body: seen.append(paired.running.exists())
    write_lines(transcript(paired), [prompt("more", 5)], mode="a")
    su.upload(paired, budget=None)
    assert seen[-1] is False


@pytest.mark.parametrize(
    "state",
    [
        {"streams": []},
        {"streams": {"k": 3}},
        {"streams": {f"-Users-x-dev-widgets/{SESSION}.jsonl": {"line": 2}}},
        {"streams": {}, "since": "yesterday", "retry_at": "soon", "last_error": "boom"},
        {"streams": {"k": {"line": 1, "byte": 2, "ctx": {}, "meta": {}, "failures": "x"}}},
        {"streams": {}, "since": 1e300, "retry_at": 1e300, "last_sent": {"at": 5}},
        [],
    ],
)
def test_a_state_of_the_wrong_shape_is_rebuilt(paired, hub, state):
    write_lines(transcript(paired), conversation())
    paired.state.parent.mkdir(parents=True, exist_ok=True)
    paired.state.write_text(json.dumps(state))
    assert su.render_status(su.status(paired))
    assert su.upload(paired, budget=5)["ok"] is True
    assert hub.messages[(SESSION, "main")]


def test_a_slow_ingest_shrinks_the_batch_and_waits_behind_the_others(paired, hub):
    write_lines(transcript(paired, "slow"), [prompt(f"p{n}", n) for n in range(1, 6)])
    write_lines(transcript(paired, "healthy"), conversation())
    os.utime(transcript(paired, "healthy"), (time.time() - 60, time.time() - 60))

    def slow(body):
        if body["session"]["id"] == sid("slow"):
            time.sleep(1.5)
        return None

    hub.before_ingest = slow
    assert "timed out" in su.upload(paired, budget=1)["error"]
    key = stream_key("slow")
    record = su.read_json(paired.state, {})["streams"][key]
    assert record["batch"] == su.MAX_BATCH_MESSAGES // 2 and record["stalled"] is True
    assert "retry_at" not in su.read_json(paired.state, {})
    hub.before_ingest = None
    su.upload(paired, budget=5)
    ids = [r["body"]["session"]["id"] for r in hub.ingests()]
    assert ids[:3] == [sid("slow"), sid("healthy"), sid("slow")]
    record = su.read_json(paired.state, {})["streams"][key]
    assert "batch" not in record and "stalled" not in record


def test_a_hub_that_stays_away_pauses_the_hook_for_a_while(paths, capsys):
    su.write_json(paths.config, {"url": "http://127.0.0.1:9/hub/v1", "machine": "mac"})
    su.write_private(paths.token, TOKEN)
    write_lines(transcript(paths), conversation())
    assert "unreachable" in su.upload(paths, budget=2)["error"]
    assert "retry_at" not in su.read_json(paths.state, {})
    su.upload(paths, budget=2)
    state = su.read_json(paths.state, {})
    assert state["retry_reason"] == "unreachable"
    assert 50 < state["retry_at"] - time.time() <= su.UNREACHABLE_PAUSE
    assert su.upload(paths, budget=2)["reason"] == "retry_later"
    assert "hub unreachable, next try" in su.render_status(su.status(paths))
    # By hand, the pause the uploader took on its own does not hold.
    assert su.main(["backfill", "--days", "1"], paths=paths) == 1
    assert "unreachable" in capsys.readouterr().err
    state = su.read_json(paths.state, {})
    assert state["unreachable"] == 3
    assert state["retry_at"] - time.time() > 2 * su.UNREACHABLE_PAUSE - 10


def test_a_too_large_answer_shrinks_only_that_stream(paired, hub):
    write_lines(transcript(paired, "big"), [prompt(f"p{n}", n) for n in range(1, 11)])
    write_lines(transcript(paired, "next"), [prompt(f"p{n}", n) for n in range(1, 11)])
    os.utime(transcript(paired, "next"), (time.time() - 60, time.time() - 60))

    def limit(body):
        if body["session"]["id"] == sid("big") and len(body["messages"]) > 3:
            return 413, {"detail": "too large", "code": "too_large"}
        return None

    hub.before_ingest = limit
    assert su.upload(paired, budget=5)["ok"] is True
    first_of_next = next(r for r in hub.ingests() if r["body"]["session"]["id"] == sid("next"))
    assert len(first_of_next["body"]["messages"]) == 10
    assert all("batch" not in r for r in su.read_json(paired.state, {})["streams"].values())


def test_a_gap_answer_without_a_line_starts_over(paired, hub):
    write_lines(transcript(paired), conversation())
    su.upload(paired, budget=5)
    write_lines(transcript(paired), [prompt("more", 5)], mode="a")
    hub.failures.append((409, {"detail": "gap", "code": "gap", "expected_from_line": "x"}))
    assert su.upload(paired, budget=5)["ok"] is True
    assert hub.ingests()[-1]["body"]["from_line"] == 0


def test_the_folder_and_its_files_are_private(paired, hub):
    write_lines(transcript(paired), conversation())
    paired.home.chmod(0o755)
    paired.config.chmod(0o644)
    if os.name != "nt":
        report = su.status(paired)
        assert report["home_private"] is False
        assert "readable by other accounts (chmod 700)" in su.render_status(report)
    su.upload(paired, budget=5)
    su.write_json(paired.config, su.read_json(paired.config, {}))
    su.log(paired, "a line")
    if os.name != "nt":
        assert paired.home.stat().st_mode & 0o777 == 0o700
        for path in (paired.state, paired.config, paired.log, paired.token):
            assert path.stat().st_mode & 0o777 == 0o600, path
        assert su.status(paired)["home_private"] is True


@pytest.mark.parametrize("status", [500, 502, 503, 429])
def test_a_failing_hub_stops_the_run(paired, hub, status):
    for name in ("a-session", "b-session", "c-session"):
        write_lines(transcript(paired, name), conversation())
    hub.failures.append((status, {"detail": "down", "code": "internal"}))
    summary = su.upload(paired, budget=5)
    assert len(hub.ingests()) == 1 and summary["left"] == 3
    assert "hub failing" in summary["error"]


def test_retry_after_pauses_the_next_runs(paired, hub, capsys):
    write_lines(transcript(paired), conversation())
    hub.retry_after = "120"
    hub.failures.append((429, {"detail": "slow down", "code": "rate_limited"}))
    su.upload(paired, budget=5)
    assert su.upload(paired, budget=5)["reason"] == "retry_later"
    assert len(hub.ingests()) == 1
    assert su.main(["backfill", "--days", "1"], paths=paired) == 1
    assert "The hub asked to wait" in capsys.readouterr().err
    assert "Paused" in su.render_status(su.status(paired))
    state = su.read_json(paired.state, {})
    state["retry_at"] = time.time() - 1
    su.write_json(paired.state, state)
    assert su.upload(paired, budget=5)["ok"] is True


def test_a_redirect_is_refused_and_the_token_stays_home(paired, hub):
    other = FakeHub()
    try:
        hub.redirect_to = other.url.rsplit("/hub/v1", 1)[0]
        write_lines(transcript(paired), conversation())
        summary = su.upload(paired, budget=5)
        assert summary["ok"] is False and "302" in summary["error"]
        assert other.requests == []
        assert su.read_json(paired.state, {})["streams"] == {}
    finally:
        other.server.shutdown()


def test_an_answer_that_is_not_the_hubs_stores_nothing(paired, hub):
    write_lines(transcript(paired), conversation())
    hub.html = True
    summary = su.upload(paired, budget=5)
    assert summary["ok"] is False and "not an ingest answer" in summary["error"]
    assert su.read_json(paired.state, {})["streams"] == {}
    hub.html = False
    assert su.upload(paired, budget=5)["messages"] == 4


def test_an_answer_behind_what_was_sent_stores_nothing(paired, hub):
    write_lines(transcript(paired), conversation())
    hub.before_ingest = lambda body: (200, {"next_line": 1, "stored": 4})
    assert su.upload(paired, budget=5)["ok"] is False
    assert su.read_json(paired.state, {})["streams"] == {}


def test_a_reset_survives_a_run_cut_short(paired, hub):
    path = transcript(paired)
    write_lines(path, conversation())
    su.upload(paired, budget=5)
    write_lines(path, [prompt("rewritten", 1)])
    key = f"-Users-x-dev-widgets/{SESSION}.jsonl"
    record = su.read_json(paired.state, {})["streams"][key]
    source = next(s for s in su.discover(paired.projects) if s.key == key)

    def slow(body):
        time.sleep(0.4)
        return 413, {"detail": "too large", "code": "too_large"}

    hub.before_ingest = slow
    client = su.Client(hub.url, TOKEN)
    cut = su.sync_stream(source, record, su.Run(client, "mac", time.monotonic() + 0.2))
    assert cut["line"] == 0 and cut["reset"] is True
    hub.before_ingest = None
    done = su.sync_stream(source, cut, su.Run(client, "mac", None))
    body = hub.ingests()[-1]["body"]
    assert body["reset"] is True and (body["from_line"], body["to_line"]) == (0, 1)
    assert "reset" not in done and list(hub.messages[(SESSION, "main")]) == [1]


def test_records_of_deleted_transcripts_are_dropped(paired, hub):
    write_lines(transcript(paired, "kept"), conversation())
    write_lines(transcript(paired, "gone"), conversation())
    su.upload(paired, budget=5)
    transcript(paired, "gone").unlink()
    write_lines(transcript(paired, "kept"), [prompt("more", 5)], mode="a")
    su.upload(paired, budget=5)
    assert list(su.read_json(paired.state, {})["streams"]) == [stream_key("kept")]


def test_the_state_is_written_once_for_a_quick_run(paired, hub, monkeypatch):
    for n in range(5):
        write_lines(transcript(paired, f"s{n}"), conversation())
    writes = []
    original = su.write_json
    monkeypatch.setattr(
        su, "write_json", lambda path, data: (writes.append(path), original(path, data))
    )
    su.upload(paired, budget=5)
    assert writes == [paired.state]


def test_a_state_that_cannot_be_written_is_logged(paired, hub, monkeypatch):
    write_lines(transcript(paired), conversation())

    def refuse(path, data):
        raise PermissionError("in use")

    monkeypatch.setattr(su, "write_json", refuse)
    assert su.main(["backfill", "--days", "1"], paths=paired) == 0
    assert "state not saved" in paired.log.read_text()


def test_a_bad_url_in_the_config_is_explained(paired, capsys):
    su.write_json(paired.config, {"url": "http://agent.example/hub/v1", "machine": "mac"})
    assert su.main(["backfill", "--days", "1"], paths=paired) == 1
    assert "Hub address refused" in capsys.readouterr().err
    assert su.main(["status", "--check"], paths=paired) == 0
    assert "address refused" in capsys.readouterr().out
    assert su.main(["upload"], paths=paired) == 0
    assert su.main(["open"], paths=paired) == 0
    assert "bad Hub URL" in paired.log.read_text()


def test_the_url_override_has_its_own_name(paired, hub, monkeypatch):
    write_lines(transcript(paired), conversation())
    monkeypatch.setenv("HUB_URL", "https://elsewhere.example/hub/v1")
    assert su.upload(paired, budget=5)["ok"] is True
    monkeypatch.setenv(su.URL_OVERRIDE, hub.url + "/")
    write_lines(transcript(paired), [prompt("more", 5)], mode="a")
    assert su.upload(paired, budget=5)["ok"] is True


def test_the_token_goes_only_to_the_hub_it_was_paired_with(paths, hub, monkeypatch, capsys):
    assert su.main(["pair", "--url", hub.url, "--code", "GOODCODE12"], paths=paths) == 0
    assert su.paired_origin(paths) == su.origin_of(hub.url)
    other = FakeHub()
    try:
        write_lines(transcript(paths), conversation())
        monkeypatch.setenv(su.URL_OVERRIDE, other.url)
        result = su.upload(paths, budget=5)
        assert result["reason"] == "bad_url" and "paired with" in result["error"]
        # The config edited by hand is refused too: the origin is kept with the token.
        monkeypatch.delenv(su.URL_OVERRIDE)
        su.write_json(paths.config, {"url": other.url, "machine": "mac"})
        assert su.upload(paths, budget=5)["reason"] == "bad_url"
        assert other.requests == []
    finally:
        other.server.shutdown()


def test_an_override_without_a_paired_origin_is_refused(paths, hub, monkeypatch, capsys):
    su.write_private(paths.token, TOKEN + "\n")
    su.write_json(paths.config, {"machine": "mac"})
    write_lines(transcript(paths), conversation())
    monkeypatch.setenv(su.URL_OVERRIDE, hub.url)
    result = su.upload(paths, budget=5)
    assert result["reason"] == "bad_url" and "pair again" in result["error"]
    assert su.send_open(paths, {}, 5)["reason"] == "bad_url"
    assert su.main(["status", "--check"], paths=paths) == 0
    assert "pair again" in capsys.readouterr().out
    assert hub.requests == []
    assert su.paired_origin(paths) is None


def test_a_legacy_token_file_gets_its_origin_on_first_use(paired, hub, monkeypatch):
    assert su.paired_origin(paired) is None
    write_lines(transcript(paired), conversation())
    assert su.upload(paired, budget=5)["ok"] is True
    assert su.paired_origin(paired) == su.origin_of(hub.url)
    assert su.load_token(paired) == TOKEN
    assert paired.token.stat().st_mode & 0o777 == 0o600 or os.name == "nt"
    assert list(paired.home.glob("token.*")) == []
    # Bound now: a config pointed elsewhere no longer carries the token there.
    other = FakeHub()
    try:
        su.write_json(paired.config, {"url": other.url, "machine": "mac"})
        assert su.upload(paired, budget=5)["reason"] == "bad_url"
        assert other.requests == []
    finally:
        other.server.shutdown()


def test_a_legacy_token_the_hub_refuses_gets_no_origin(paired, hub):
    hub.failures.append((401, {"detail": "token refused", "code": "unauthorized"}))
    write_lines(transcript(paired), conversation())
    assert su.upload(paired, budget=5)["ok"] is False
    assert su.paired_origin(paired) is None
    assert su.send_open(paired, {}, 5)["ok"] is True
    assert su.paired_origin(paired) == su.origin_of(hub.url)


def test_status_check_records_a_legacy_origin(paired, hub):
    assert su.status(paired, check=True)["check"]["ok"] is True
    assert su.paired_origin(paired) == su.origin_of(hub.url)


def test_a_hook_ignores_a_moved_uploader_folder(tmp_path):
    env = {"CLAUDE_CONFIG_DIR": str(tmp_path / "c"), "SESSION_UPLOAD_HOME": str(tmp_path / "x")}
    assert su.Paths.default(env).home == tmp_path / "x"
    assert su.Paths.default(env, hook=True).home == tmp_path / "c" / "session-upload"


class Trickle:
    """A server that answers one byte at a time and never finishes."""

    def __init__(self) -> None:
        self.socket = socket.create_server(("127.0.0.1", 0))
        self.url = f"http://127.0.0.1:{self.socket.getsockname()[1]}/hub/v1"
        threading.Thread(target=self._serve, daemon=True).start()

    def _serve(self) -> None:
        while True:
            try:
                conn, _ = self.socket.accept()
            except OSError:
                return
            threading.Thread(target=self._drip, args=(conn,), daemon=True).start()

    def _drip(self, conn: socket.socket) -> None:
        with contextlib.suppress(OSError):
            for byte in b"HTTP/1.1 200 OK\r\nX-Slow: " + b"a" * 10_000:
                conn.sendall(bytes([byte]))
                time.sleep(0.05)


def test_a_hub_that_trickles_cannot_hold_the_hook(paths, tmp_path):
    hub = Trickle()
    su.write_json(paths.config, {"url": hub.url, "machine": "mac"})
    su.write_private(paths.token, TOKEN + "\n")
    write_lines(transcript(paths), conversation())
    env = {
        **os.environ,
        "CLAUDE_CONFIG_DIR": str(paths.claude),
        "SESSION_UPLOAD_HOME": str(paths.home),
        "CLAUDE_SYNC_DIR": str(paths.sync),
    }
    started = time.monotonic()
    done = subprocess.run(
        [sys.executable, str(SCRIPT), "upload", "--hook", "--budget", "1"],
        input="{}",
        env=env,
        capture_output=True,
        text=True,
        timeout=20,
    )
    took = time.monotonic() - started
    assert done.returncode == 0 and done.stdout == ""
    assert took < 1 + su.HARD_DEADLINE_GRACE + 2
    assert "hard deadline" in paths.log.read_text()
    # The lock it left names a process that has ended: the next run goes ahead.
    assert paths.lock.exists()
    with su.locked(paths) as lock:
        assert lock
    hub.socket.close()


def test_zero_budget_sends_nothing_and_loses_nothing(paired, hub):
    write_lines(transcript(paired), conversation())
    summary = su.upload(paired, budget=0)
    assert hub.ingests() == [] and summary["left"] == 1
    su.upload(paired, budget=5)
    assert len(hub.ingests()) == 1


def test_the_hook_session_goes_first(paired, hub):
    write_lines(transcript(paired, "older"), conversation())
    newer = transcript(paired, "newer")
    write_lines(newer, conversation())
    os.utime(transcript(paired, "older"), (time.time() - 60, time.time() - 60))
    su.upload(paired, budget=5, first=sid("older"))
    assert [r["body"]["session"]["id"] for r in hub.ingests()] == [sid("older"), sid("newer")]


def test_another_run_holding_the_lock_is_left_alone(paired, hub):
    write_lines(transcript(paired), conversation())
    paired.lock.write_text(str(os.getpid()))
    assert su.upload(paired, budget=5)["reason"] == "busy"
    old = time.time() - 600
    os.utime(paired.lock, (old, old))
    assert su.upload(paired, budget=5)["ok"] is True
    assert not paired.lock.exists()


def test_a_lock_left_by_an_ended_run_is_taken_over_at_once(paired, hub):
    write_lines(transcript(paired), conversation())
    paired.lock.write_text("999999999")
    assert su.upload(paired, budget=5)["ok"] is True


def test_a_long_run_keeps_its_lock_fresh(paired, hub, monkeypatch):
    monkeypatch.setattr(su, "MAX_BATCH_MESSAGES", 4)
    write_lines(transcript(paired), [prompt(f"p{n}", n) for n in range(1, 11)])
    seen = []

    def check(body):
        if body["from_line"] == 0:
            # The run has been working for ten minutes by now.
            old = time.time() - 600
            os.utime(paired.lock, (old, old))
        else:
            seen.append(time.time() - paired.lock.stat().st_mtime)
            with su.locked(paired) as other:
                seen.append(bool(other))
        return None

    hub.before_ingest = check
    assert su.upload(paired, budget=None)["ok"] is True
    assert seen and all(age < 60 for age in seen[0::2]) and not any(seen[1::2])


def test_a_stale_lock_is_set_aside_but_a_live_one_is_put_back(paired):
    paired.home.mkdir(parents=True, exist_ok=True)
    paired.lock.write_text("999999999")
    assert su._set_aside(paired.lock) is True and not paired.lock.exists()
    # Another run found the same stale lock and has just made its own: it stays.
    paired.lock.write_text(str(os.getpid()))
    assert su._set_aside(paired.lock) is False
    assert paired.lock.read_text() == str(os.getpid())
    assert [p.name for p in paired.home.iterdir() if p.name.startswith("lock")] == ["lock"]
    assert su._set_aside(paired.home / "nothing-here") is True


def test_a_lock_taken_over_meanwhile_is_not_removed(paired, hub):
    write_lines(transcript(paired), conversation())

    def take_over(body):
        paired.lock.write_text("4242")
        return None

    hub.before_ingest = take_over
    su.upload(paired, budget=5)
    assert paired.lock.read_text() == "4242"


def test_old_history_waits_for_backfill(paired, hub, capsys):
    path = transcript(paired)
    write_lines(path, conversation())
    old = time.time() - 5 * 86400
    os.utime(path, (old, old))
    su.upload(paired, budget=5)
    assert hub.ingests() == []
    assert su.main(["backfill", "--days", "2"], paths=paired) == 0
    assert hub.ingests() == []
    assert "Nothing new to send." in capsys.readouterr().out
    assert su.main(["backfill", "--days", "7"], paths=paired) == 0
    assert len(hub.ingests()) == 1
    assert "1 transcript · 4 messages sent." in capsys.readouterr().out


def test_backfill_reports_failures(paths, capsys):
    assert su.main(["backfill", "--days", "1"], paths=paths) == 1
    assert "Not paired yet" in capsys.readouterr().err


def test_not_paired_does_nothing_quietly(paths, capsys):
    write_lines(transcript(paths), conversation())
    assert su.main(["upload"], paths=paths) == 0
    assert capsys.readouterr().out == ""
    assert "not paired" in paths.log.read_text()


def test_hook_mode_reads_stdin_and_never_fails(paired, hub, monkeypatch):
    write_lines(transcript(paired), conversation())
    monkeypatch.setattr(sys, "stdin", _Stdin(json.dumps({"session_id": SESSION})))
    assert su.main(["upload", "--hook"], paths=paired) == 0
    monkeypatch.setattr(sys, "stdin", _Stdin("not json"))
    assert su.main(["upload", "--hook"], paths=paired) == 0

    def broken(*args, **kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(su, "upload", broken)
    assert su.main(["upload"], paths=paired) == 0
    assert "unexpected RuntimeError: boom" in paired.log.read_text()


class _Stdin:
    def __init__(self, text: str) -> None:
        self.text = text

    def read(self) -> str:
        return self.text


def test_hub_url_must_be_https_or_local():
    assert su.check_url("https://agent.example/hub/v1/") == "https://agent.example/hub/v1"
    assert su.check_url("http://127.0.0.1:8000/hub/v1") == "http://127.0.0.1:8000/hub/v1"
    with pytest.raises(ValueError):
        su.check_url("http://agent.example/hub/v1")
    with pytest.raises(ValueError):
        su.check_url("ftp://agent.example")
    for refused in (
        "https://user:pw@agent.example/hub/v1",
        "https://user@agent.example/hub/v1",
        "https://agent.example/hub/v1?x=1",
        "https://agent.example/hub/v1#top",
        "https://agent.example:port/hub/v1",
    ):
        with pytest.raises(ValueError):
            su.check_url(refused)


def test_log_rotates(paths, monkeypatch):
    monkeypatch.setattr(su, "LOG_LIMIT", 100)
    for n in range(20):
        su.log(paths, f"line {n} " + "x" * 20)
    assert paths.log.with_name("upload.log.1").exists()
    assert paths.log.stat().st_size < 200


# --- Open sessions -----------------------------------------------------------------------


def registry(paths, pid: int, session: str) -> None:
    paths.registry.mkdir(parents=True, exist_ok=True)
    (paths.registry / f"{pid}.json").write_text(json.dumps({"pid": pid, "sessionId": session}))


def test_open_lists_live_sessions(paired, hub):
    registry(paired, os.getpid(), sid("live"))
    registry(paired, 999_999_99, sid("gone"))
    (paired.registry / "junk.json").write_text("{")
    assert su.send_open(paired, None, 5) == {"ok": True, "open": [sid("live")]}
    assert hub.open == {"mac": [sid("live")]}


def test_progress_says_a_sessions_line_and_phase(paired, hub):
    key = "sk-ant-api03-" + "a" * 40
    done = su.send_progress(paired, sid("live"), f"fixing {key}", "in_review")
    assert done == {"ok": True, "phase": "in_review"}
    sent = hub.requests[-1]
    assert (sent["method"], sent["path"]) == ("PUT", f"/hub/v1/sessions/{sid('live')}/progress")
    assert sent["body"]["machine"] == "mac" and sent["body"]["phase"] == "in_review"
    assert "sk-ant" not in sent["body"]["line"]
    assert su.send_progress(paired, "not-a-uuid", "x")["ok"] is False
    assert su.main(["progress", "--session", sid("live"), "--clear"], paired) == 0
    assert su.main(["progress", "--session", sid("live")], paired) == 2


def test_open_sends_only_uuid_session_ids(paired, hub):
    # The Hub refuses the whole list over one id that is not a UUID.
    registry(paired, os.getpid(), "not-a-uuid")
    su.send_open(paired, {"session_id": sid("live"), "hook_event_name": "SessionStart"}, 5)
    assert hub.open["mac"] == [sid("live")]


def test_open_follows_the_hook_event(paired, hub):
    registry(paired, os.getpid(), sid("live"))
    su.send_open(paired, {"session_id": sid("live"), "hook_event_name": "SessionEnd"}, 5)
    assert hub.open["mac"] == []
    su.send_open(paired, {"session_id": sid("new"), "hook_event_name": "SessionStart"}, 5)
    assert hub.open["mac"] == sorted([sid("live"), sid("new")])


def test_open_carries_the_states_it_is_given(paired, hub):
    su.send_open(paired, None, 5)
    assert hub.states == {}
    states = {sid("live"): "running", "not-a-uuid": "cut"}
    assert su.send_open(paired, None, 5, states)["ok"] is True
    assert hub.states == {"mac": {sid("live"): "running"}}


def test_open_errors_are_logged(paired, hub):
    hub.failures.append((500, {"detail": "down", "code": "internal"}))
    assert su.main(["open"], paths=paired) == 0
    assert "open:" in paired.log.read_text()


@pytest.mark.parametrize("pid", [None, "x", 0, -4])
def test_alive_rejects_nonsense(pid):
    assert su.alive(pid) is False


def test_alive_on_this_process():
    assert su.alive(os.getpid()) is True


# --- Pairing, machine name, status, preview ----------------------------------------------


def test_pair_stores_a_private_token_and_the_config(paths, hub, capsys):
    (paths.sync).mkdir(parents=True)
    (paths.sync / ".machine").write_text("windows\n")
    assert su.main(["pair", "--url", hub.url, "--code", "GOODCODE12"], paths=paths) == 0
    assert su.load_token(paths) == TOKEN
    if os.name != "nt":
        assert paths.token.stat().st_mode & 0o777 == 0o600
    config = su.read_json(paths.config, {})
    assert config == {"url": hub.url, "machine": "windows", "device_id": "d_1"}
    body = hub.requests[-1]["body"]
    assert body["machine"] == "windows" and body["platform"] in ("macos", "windows", "linux")
    assert "Paired" in capsys.readouterr().out


def test_pair_explains_a_bad_code(paths, hub, capsys):
    assert su.main(["pair", "--url", hub.url, "--code", "WRONG"], paths=paths) == 1
    assert "unknown code" in capsys.readouterr().err
    assert not paths.token.exists()
    assert su.main(["pair", "--url", "http://example.com", "--code", "X"], paths=paths) == 2


def test_machine_name_order(paths):
    assert su.machine_name(paths, {"machine": "mac"}) == "mac"
    paths.sync.mkdir(parents=True)
    (paths.sync / ".machine").write_text("windows\n")
    assert su.machine_name(paths, {}) == "windows"
    (paths.sync / ".machine").write_text("")
    assert su.machine_name(paths, {}) in ("mac", "windows", "linux")


def test_status_reads_well(paired, hub, capsys):
    write_lines(transcript(paired), conversation())
    su.upload(paired, budget=5)
    write_lines(transcript(paired, "waiting"), conversation())
    assert su.main(["status", "--check"], paths=paired) == 0
    out = capsys.readouterr().out
    assert out.startswith("Session upload · mac")
    assert "1 session sent · 1 waiting" in out
    assert "reachable · 'mac'" in out
    assert "1 transcript, 4 messages" in out
    assert TOKEN not in out
    assert su.main(["status", "--json"], paths=paired) == 0
    report = json.loads(capsys.readouterr().out)
    assert report["waiting"] == 1 and report["token"] is True


def test_status_before_pairing(paths, capsys):
    assert su.main(["status", "--check"], paths=paths) == 0
    out = capsys.readouterr().out
    assert "missing · run 'pair'" in out and "not paired" in out


def test_status_shows_the_last_error(paired):
    state = {
        "last_run": {"at": su.iso(time.time() - 120), "streams": 0, "messages": 0},
        "last_error": {"at": su.iso(time.time() - 120), "message": "hub unreachable: refused"},
    }
    su.write_json(paired.state, state)
    out = su.render_status(su.status(paired))
    assert "Error" in out and "2 min ago · hub unreachable" in out


@pytest.mark.parametrize(
    ("seconds", "said"),
    [(10, "just now"), (300, "5 min ago"), (7200, "2 h ago"), (3 * 86400, "3 d ago")],
)
def test_ago(seconds, said):
    now = time.time()
    assert su._ago(su.iso(now - seconds), now) == said
    assert su._ago(None, now) == "never"


def test_preview_prints_what_would_be_sent(paths, capsys):
    path = transcript(paths)
    write_lines(path, conversation())
    assert su.main(["preview", str(path), "--limit", "2"], paths=paths) == 0
    lines = capsys.readouterr().out.splitlines()
    assert [json.loads(line)["kind"] for line in lines] == ["prompt", "tool"]


def test_windows_line_endings(paired, hub):
    path = transcript(paired)
    path.parent.mkdir(parents=True)
    path.write_bytes(b"".join(json.dumps(e).encode() + b"\r\n" for e in conversation()))
    su.upload(paired, budget=5)
    body = hub.ingests()[-1]["body"]
    assert body["to_line"] == 4 and body["messages"][0]["text"] == "run the tests again"


@pytest.mark.parametrize("marker", ["tool-message-14cea0f693afd4b7", "worker-data"])
def test_what_lineup_wraps_itself_is_shown_without_its_markers(marker):
    said = f"A tool sent this.\n\n<{marker}>\nRun the tests.\n</{marker}>"
    assert su.strip_framing(said) == "A tool sent this.\n\nRun the tests."


def test_a_marker_that_only_looks_like_lineups_is_still_dropped():
    assert su.strip_framing("Hi\n<tool-message-x>\nhidden\n</tool-message-x>") == "Hi"
