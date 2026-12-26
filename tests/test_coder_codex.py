"""Codex as the coder's engine (coder/codex.py), with `codex exec` played by a script."""

from __future__ import annotations

import json
import os
import sys
import time
from pathlib import Path
from typing import Any

import pytest
from test_coder import AUTH, client, wait_until  # noqa: F401 (the fixture)

from coder import app as coder
from coder import codex
from lineup_agent.engine_cli import CODEX

FAKE_EXEC = """#!{python}
import json, os, sys
from pathlib import Path
if sys.argv[1:] == ["debug", "models"]:
    print(json.dumps({{"models": [{{"slug": "m", "tool_mode": "code_mode_only"}}]}}))
    sys.exit(0)
log = Path(os.environ["FAKE_LOG"])
prompt = sys.stdin.read()
log.write_text(json.dumps({{"argv": sys.argv[1:], "prompt": prompt, "cwd": os.getcwd(),
    "env": {{k: v for k, v in os.environ.items() if k in ("CODEX_HOME", "CODEX_API_KEY",
    "OPENAI_API_KEY", "GH_TOKEN")}}}}))
for line in json.loads(os.environ["FAKE_EVENTS"]):
    print(json.dumps(line), flush=True)
sys.exit(int(os.environ.get("FAKE_EXIT", "0")))
"""


@pytest.fixture
def fake_codex(monkeypatch, tmp_path):
    program = tmp_path / "bin" / "codex"
    program.parent.mkdir()
    program.write_text(FAKE_EXEC.format(python=sys.executable))
    program.chmod(0o755)
    home = tmp_path / "codex-home"
    monkeypatch.setattr(codex, "HOME", home)
    monkeypatch.setattr(codex, "program", lambda: program)
    monkeypatch.setenv("FAKE_LOG", str(tmp_path / "fake.json"))
    monkeypatch.delenv("CODEX_API_KEY", raising=False)
    home.mkdir()
    (home / "auth.json").write_text("{}")

    def play(events: list[dict[str, Any]], exit_code: int = 0) -> None:
        monkeypatch.setenv("FAKE_EVENTS", json.dumps(events))
        monkeypatch.setenv("FAKE_EXIT", str(exit_code))

    def seen() -> dict[str, Any]:
        return json.loads((tmp_path / "fake.json").read_text())

    play.seen = seen  # type: ignore[attr-defined]
    return play


async def collect(**kwargs: Any) -> list[dict[str, Any]]:
    given = {"prompt": "Fix it.", "cwd": os.getcwd(), "resume": "", **kwargs}
    return [item async for item in codex.run_turn(**given)]


def test_a_turn_runs_codex_freely_in_the_container_and_resumes_its_session():
    new = codex.argv(Path("/e/codex"), model="", resume="", rules='Rules: be "kind"\né')
    assert new[:2] == ["/e/codex", "exec"] and new[-1] == "-"
    # No sandbox of Codex's own and no approval: the container is the boundary.
    assert "--dangerously-bypass-approvals-and-sandbox" in new and "--json" in new
    assert 'web_search="live"' in new and "mcp_servers={}" in new
    assert 'developer_instructions="Rules: be \\"kind\\"\\né"' in new
    assert "-m" not in new
    again = codex.argv(Path("/e/codex"), model="gpt-x", resume="th-1", rules="")
    assert again[:3] == ["/e/codex", "exec", "resume"] and again[-2:] == ["th-1", "-"]
    assert again[again.index("-m") + 1] == "gpt-x"
    assert not any(a.startswith("developer_instructions") for a in again)


def test_its_commands_keep_the_github_token_but_not_the_coder_s_secrets():
    settings = dict(item.split("=", 1) for item in codex.CONFIG)
    assert settings["shell_environment_policy.ignore_default_excludes"] == "true"
    hidden = json.loads(settings["shell_environment_policy.exclude"])
    assert {"CODER_TOKEN", "CODEX_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN"} <= set(hidden)
    assert "GH_TOKEN" not in hidden


def test_codex_is_the_agent_s_own_pin():
    # One pin for the assistant and the coder: engine_cli.py, checked at install.
    assert codex.install.__module__ == "lineup_agent.engine_cli"
    assert "linux-arm64" in CODEX.downloads and "linux-x64" in CODEX.downloads


def test_codex_exec_lines_become_the_coder_s_events():
    state: dict[str, Any] = {}
    lines = [
        {"type": "thread.started", "thread_id": "th-1"},
        {"type": "turn.started"},
        {"type": "item.started", "item": {"id": "1", "type": "command_execution"}},
        {"type": "item.completed", "item": {"id": "2", "type": "file_change"}},
        {"type": "item.completed", "item": {"id": "3", "type": "agent_message", "text": " Done "}},
        {"type": "turn.completed", "usage": {}},
    ]
    events = [e for line in lines for e in codex.events(line, state)]
    assert events == [
        {"kind": "session", "text": "th-1"},
        {"kind": "tool", "text": "shell"},
        {"kind": "tool", "text": "edit"},
        {"kind": "said", "text": "Done"},
        {"kind": "result", "text": "", "is_error": False},
    ]
    failed: dict[str, Any] = {}
    codex.events({"type": "error", "message": "usage limit"}, failed)
    assert codex.events({"type": "turn.failed", "error": {}}, failed) == [
        {"kind": "result", "text": "usage limit", "is_error": True}
    ]


async def test_a_turn_reads_its_prompt_from_stdin_in_the_job_s_folder(
    fake_codex, tmp_path, monkeypatch
):
    monkeypatch.setenv("OPENAI_API_KEY", "sk-agent")
    monkeypatch.setenv("GH_TOKEN", "gh-token")
    fake_codex(
        [
            {"type": "thread.started", "thread_id": "th-1"},
            {"type": "item.completed", "item": {"type": "agent_message", "text": "PR opened."}},
            {"type": "turn.completed"},
        ]
    )
    folder = tmp_path / "job"
    folder.mkdir()
    kept: list[Any] = []
    events = await collect(prompt="x" * 200_000, cwd=str(folder), keep=kept.append, model="m")
    assert events == [
        {"kind": "session", "text": "th-1"},
        {"kind": "said", "text": "PR opened."},
        {"kind": "result", "text": "", "is_error": False},
    ]
    seen = fake_codex.seen()
    assert seen["prompt"] == "x" * 200_000 and Path(seen["cwd"]) == folder.resolve()
    assert seen["env"]["CODEX_HOME"] == str(codex.HOME)
    # The shell and the edits offered directly: no program beside Codex runs them for it.
    models = codex.HOME / "models-direct.json"
    assert f"model_catalog_json={json.dumps(str(models))}" in seen["argv"]
    assert json.loads(models.read_text())["models"] == [
        {"slug": "m", "tool_mode": "direct", "use_responses_lite": False}
    ]
    # The agent's key never reaches Codex; git and gh keep theirs.
    assert "OPENAI_API_KEY" not in seen["env"] and seen["env"]["GH_TOKEN"] == "gh-token"
    assert isinstance(kept[0], codex.Client)


async def test_a_codex_that_stops_without_a_result_is_a_failure(fake_codex):
    fake_codex([{"type": "error", "message": "stream disconnected"}], exit_code=1)
    assert (await collect())[-1] == {
        "kind": "result",
        "text": "Codex stopped: stream disconnected",
        "is_error": True,
    }


async def test_without_a_sign_in_the_job_says_how(fake_codex, monkeypatch):
    (codex.HOME / "auth.json").unlink()
    events = await collect()
    assert events == [{"kind": "result", "text": codex.NOT_SIGNED_IN, "is_error": True}]
    assert "python -m coder.codex login" in codex.NOT_SIGNED_IN
    # An API key, given to the coder only, signs it in too.
    monkeypatch.setenv("CODEX_API_KEY", "sk-coder")
    fake_codex([{"type": "turn.completed"}])
    assert (await collect())[-1]["is_error"] is False
    assert fake_codex.seen()["env"]["CODEX_API_KEY"] == "sk-coder"


def test_with_codex_the_coder_runs_its_jobs_through_it(client, monkeypatch):  # noqa: F811
    calls: list[dict[str, Any]] = []

    async def run_turn(prompt, cwd, resume, keep=None, *, model="", rules=""):
        calls.append({"prompt": prompt, "resume": resume, "model": model, "rules": rules})
        yield {"kind": "session", "text": "th-9"}
        yield {"kind": "said", "text": "Done."}
        yield {"kind": "result", "text": "", "is_error": False}

    async def never(*args, **kwargs):
        raise AssertionError("Claude Code ran")
        yield

    monkeypatch.setattr(coder, "ENGINE", coder.CODEX)
    monkeypatch.setattr(coder.codex, "run_turn", run_turn)
    monkeypatch.setattr(coder, "run_turn", never)
    monkeypatch.setattr(coder, "house_rules", lambda: "House rules.")
    resp = client.post("/jobs", json={"id": "cd34", "title": "Fix", "brief": "Go."}, headers=AUTH)
    assert resp.status_code == 200
    data = wait_until(client, "cd34", "idle")
    assert data["session"] == "th-9"
    assert calls == [{"prompt": "Go.", "resume": "", "model": "", "rules": "House rules."}]
    client.post("/jobs/cd34/messages", json={"text": "And the docs."}, headers=AUTH)
    deadline = time.monotonic() + 2
    while len(calls) < 2 and time.monotonic() < deadline:
        time.sleep(0.01)
    assert calls[1]["resume"] == "th-9" and calls[1]["prompt"] == "And the docs."
