"""The coder sending its sessions and their states to the hub (coder/hub_report.py)."""

from __future__ import annotations

import gzip
import json
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from typing import Any

import pytest

from coder import cleanup, hub_report, setup

JOB = "11111111-2222-4333-8444-555555555555"
CUT = "66666666-7777-4888-8999-000000000000"


class Hub:
    """Answers the uploader's ingest and open requests, and keeps what they carried."""

    def __init__(self) -> None:
        self.ingested: list[dict[str, Any]] = []
        self.opened: list[dict[str, Any]] = []
        hub = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args: Any) -> None:
                pass

            def _body(self) -> dict[str, Any]:
                raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                if self.headers.get("Content-Encoding") == "gzip":
                    raw = gzip.decompress(raw)
                return json.loads(raw or b"{}")

            def _answer(self, body: dict[str, Any]) -> None:
                data = json.dumps(body).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_POST(self) -> None:  # noqa: N802
                body = self._body()
                hub.ingested.append(body)
                self._answer({"next_line": body["to_line"], "stored": len(body["messages"])})

            def do_PUT(self) -> None:  # noqa: N802
                body = self._body()
                if self.path.endswith("/sessions/status"):
                    return self._answer({"machine": body["machine"], "stored": True})
                hub.opened.append(body)
                self._answer({"machine": body["machine"], "open": body["open"]})

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}/hub/v1"
        Thread(target=self.server.serve_forever, daemon=True).start()


@pytest.fixture
def hub():
    server = Hub()
    yield server
    server.server.shutdown()


@pytest.fixture
def su():
    return hub_report.uploader()


@pytest.fixture
def paths(su, tmp_path):
    found = su.Paths(
        claude=tmp_path / "claude", home=tmp_path / "claude" / "session-upload", sync=tmp_path
    )
    found.projects.mkdir(parents=True)
    return found


def transcript(config: Path, session: str, *, ended: bool, mtime: float) -> None:
    base = {
        "cwd": "/work/jobs/j1/lineup",
        "entrypoint": "sdk-py",
        "sessionId": session,
    }
    lines = [
        {**base, "type": "user", "uuid": "u1", "message": {"role": "user", "content": "Fix it"}},
        {
            **base,
            "type": "assistant",
            "uuid": "u2",
            "message": {
                "role": "assistant",
                "content": [{"type": "text", "text": "Done."}],
                "stop_reason": "end_turn" if ended else None,
            },
        },
    ]
    file = config / "projects" / "-work-jobs-j1" / f"{session}.jsonl"
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text("".join(json.dumps(line) + "\n" for line in lines))
    os.utime(file, (mtime, mtime))


def test_nothing_leaves_before_the_coder_is_paired(su, paths, hub):
    transcript(paths.claude, JOB, ended=True, mtime=time.time())
    assert hub_report.report(su, paths) == {"paired": False}
    assert hub.ingested == [] and hub.opened == []


def test_a_job_s_transcript_and_every_state_reach_the_hub(su, paths, hub, monkeypatch):
    su.write_json(paths.config, {"url": hub.url, "machine": "coder"})
    su.write_private(paths.token, "hub_test\n")
    now = time.time()
    monkeypatch.setattr(hub_report, "BOOTED", now - 60)
    transcript(paths.claude, JOB, ended=True, mtime=now - 10)
    transcript(paths.claude, CUT, ended=False, mtime=now - 3600)
    done = hub_report.report(su, paths, now)
    assert done["paired"] is True and done["open"]["ok"] is True
    assert {b["session"]["id"] for b in hub.ingested} == {JOB, CUT}
    assert all(b["machine"] == "coder" for b in hub.ingested)
    [opened] = hub.opened
    assert opened["machine"] == "coder"
    assert opened["states"] == {JOB: "waiting", CUT: "cut"}


def test_a_closed_job_no_longer_waits_unless_it_is_written_to_again(paths, tmp_path, monkeypatch):
    monkeypatch.setattr(cleanup, "WORK", tmp_path)
    (tmp_path / "jobs").mkdir()
    (tmp_path / "jobs" / "ab12.json").write_text(json.dumps({"id": "ab12", "session_id": JOB}))
    now = time.time()
    monkeypatch.setattr(hub_report, "BOOTED", now - 7200)
    transcript(paths.claude, JOB, ended=True, mtime=now - 600)
    transcript(paths.claude, CUT, ended=True, mtime=now - 600)
    assert hub_report.states(now, paths.claude) == {JOB: "waiting", CUT: "waiting"}
    cleanup.mark_closed("ab12")
    assert hub_report.states(now, paths.claude) == {CUT: "waiting"}
    # A mark that cannot be written does not stop the cleanup that follows.
    monkeypatch.setattr(cleanup, "WORK", tmp_path / "gone")
    cleanup.mark_closed("ab12")
    monkeypatch.setattr(cleanup, "WORK", tmp_path)
    transcript(paths.claude, JOB, ended=False, mtime=now + 60)
    assert hub_report.states(now + 61, paths.claude) == {JOB: "running", CUT: "waiting"}


def test_setup_names_the_machine_coder_for_the_uploader(tmp_path, monkeypatch, su):
    monkeypatch.setattr(setup, "CONFIG", tmp_path / "claude")
    monkeypatch.setattr(setup, "REPOS", tmp_path / "repos")
    monkeypatch.setattr(setup, "SYNC", tmp_path / "sync")
    setup.main()
    paths = su.Paths(claude=tmp_path / "claude", home=tmp_path / "up", sync=tmp_path / "sync")
    assert su.machine_name(paths, {}) == "coder"
