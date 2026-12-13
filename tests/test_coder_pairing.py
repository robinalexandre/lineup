"""The coder pairing its uploader and runner on the agent's word (coder/pairing.py)."""

from __future__ import annotations

import gzip
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from typing import Any

import pytest
from fastapi.testclient import TestClient

from coder import app as coder_app
from coder import pairing


class Hub:
    """Answers a pairing with a token for the code it was given, and keeps what it saw."""

    def __init__(self) -> None:
        self.paired: list[dict[str, Any]] = []
        self.polls = 0
        hub = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args: Any) -> None:
                pass

            def do_POST(self) -> None:  # noqa: N802
                raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                if self.headers.get("Content-Encoding") == "gzip":
                    raw = gzip.decompress(raw)
                body = json.loads(raw or b"{}")
                if self.path.endswith("/devices/pair"):
                    hub.paired.append(body)
                    answer: dict[str, Any] = {
                        "token": f"token-for-{body['code']}",
                        "device": {"id": f"dev-{len(hub.paired)}"},
                    }
                else:
                    hub.polls += 1
                    answer = {"enabled": False}
                data = json.dumps(answer).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        Thread(target=self.server.serve_forever, daemon=True).start()

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.server.server_address[1]}/hub/v1"


@pytest.fixture
def hub():
    fake = Hub()
    yield fake
    fake.server.shutdown()
    fake.server.server_close()


@pytest.fixture
def coder(monkeypatch, tmp_path):
    config = tmp_path / "claude"
    repos = tmp_path / "repos"
    repos.mkdir()
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(config))
    monkeypatch.delenv("SESSION_UPLOAD_HOME", raising=False)
    monkeypatch.setattr(pairing, "REPOS", repos)
    monkeypatch.setattr(coder_app, "TOKEN", "coder-secret")
    return config, repos


def checkout(repos: Path, name: str) -> None:
    (repos / name / ".git").mkdir(parents=True)


def runner_config(config: Path) -> dict[str, Any]:
    return json.loads((config / "session-upload" / "remote.json").read_text())


def test_both_are_paired_as_the_coder_with_the_runner_on(coder, hub):
    config, repos = coder
    checkout(repos, "shop")
    checkout(repos, "api")
    (repos / "notes").mkdir()

    state = pairing.pair(hub.url, "UPLOAD1", "RUNNER1")

    assert state == {"uploader": True, "runner": True}
    assert [(p["code"], p["machine"], p["name"]) for p in hub.paired] == [
        ("UPLOAD1", "coder", "coder"),
        ("RUNNER1", "coder", "coder runner"),
    ]
    assert (config / "session-upload" / "token").read_text().startswith("token-for-UPLOAD1\n")
    assert (config / "session-upload" / "runner-token").read_text().startswith("token-for-RUNNER1")
    saved = runner_config(config)
    assert saved["enabled"] is True
    assert saved["repos"] == {"api": str(repos / "api"), "shop": str(repos / "shop")}
    assert saved["default"] == "api"
    assert hub.polls == 1


def test_a_pairing_that_exists_is_never_overwritten(coder, hub):
    config, _ = coder
    pairing.pair(hub.url, "UPLOAD1", "RUNNER1")
    first = (config / "session-upload" / "runner-token").read_text()

    again = pairing.pair(hub.url, "UPLOAD2", "RUNNER2")

    assert again == {"uploader": True, "runner": True}
    assert len(hub.paired) == 2
    assert (config / "session-upload" / "runner-token").read_text() == first


def test_only_the_missing_one_is_paired(coder, hub):
    config, _ = coder
    pairing.pair(hub.url, "UPLOAD1", None)
    assert pairing.state(pairing.remote()) == {"uploader": True, "runner": False}
    assert not (config / "session-upload" / "remote.json").exists()

    pairing.pair(hub.url, "UPLOAD2", "RUNNER2")

    assert [p["code"] for p in hub.paired] == ["UPLOAD1", "RUNNER2"]
    assert runner_config(config)["enabled"] is True


def test_the_runner_waits_for_repositories_and_a_later_call_allows_them(coder, hub):
    config, repos = coder
    pairing.pair(hub.url, "UPLOAD1", "RUNNER1")
    assert runner_config(config)["repos"] == {}

    checkout(repos, "shop")
    pairing.pair(hub.url, None, None)

    assert runner_config(config)["repos"] == {"shop": str(repos / "shop")}
    assert runner_config(config)["default"] == "shop"


def test_what_the_user_changed_stays_changed(coder, hub):
    config, repos = coder
    checkout(repos, "shop")
    checkout(repos, "api")
    pairing.pair(hub.url, "UPLOAD1", "RUNNER1")
    saved = runner_config(config)
    saved["enabled"] = False
    del saved["repos"]["api"]
    (config / "session-upload" / "remote.json").write_text(json.dumps(saved))
    checkout(repos, "web")

    pairing.pair(hub.url, None, None)

    after = runner_config(config)
    assert after["enabled"] is False
    assert sorted(after["repos"]) == ["shop", "web"]


def test_a_refused_code_is_reported_and_leaves_the_runner_unpaired(coder, monkeypatch):
    config, _ = coder
    state = pairing.pair("http://example.com/hub/v1", "UPLOAD1", "RUNNER1")

    assert state["uploader"] is False
    assert state["runner"] is False
    assert set(state["errors"]) == {"uploader", "runner"}
    assert not (config / "session-upload" / "runner-token").exists()


def test_the_routes_need_the_coders_token(coder, hub):
    with TestClient(coder_app.app) as client:
        assert client.get("/pairing").status_code == 401
        assert client.post("/pairing", json={"hub_url": hub.url}).status_code == 401
        wrong = {"Authorization": "Bearer nope"}
        assert client.get("/pairing", headers=wrong).status_code == 401


def test_the_routes_say_what_is_paired_and_pair_the_rest(coder, hub):
    right = {"Authorization": "Bearer coder-secret"}
    with TestClient(coder_app.app) as client:
        assert client.get("/pairing", headers=right).json() == {"uploader": False, "runner": False}
        answer = client.post(
            "/pairing",
            json={"hub_url": hub.url, "uploader_code": "UPLOAD1", "runner_code": "RUNNER1"},
            headers=right,
        )
        assert answer.status_code == 200
        assert answer.json() == {"uploader": True, "runner": True}
        assert client.get("/pairing", headers=right).json() == {"uploader": True, "runner": True}
        assert client.post("/pairing", json={}, headers=right).status_code == 422
