"""OpenCode as the coder's engine (coder/opencode.py), with `opencode run` played by a script.
The lines it prints are those of OpenCode 2.6.7."""

from __future__ import annotations

import json
import os
import re
import sys
from pathlib import Path
from typing import Any

import pytest
from test_coder import AUTH, client, wait_until  # noqa: F401 (the fixture)
from test_llm import provider_env

from coder import app as coder
from coder import opencode, remote_control
from lineup_agent.engine_cli import OPENCODE

FAKE_RUN = """#!{python}
import json, os, sys
from pathlib import Path
config = json.loads(os.environ["OPENCODE_CONFIG_CONTENT"])
key = next(iter(config["provider"].values()))["options"].get("apiKey", "")
Path(os.environ["FAKE_LOG"]).write_text(json.dumps({{"argv": sys.argv[1:], "config": config,
    "prompt": sys.stdin.read(), "cwd": os.getcwd(), "env": dict(os.environ),
    "key": Path(key[6:-1]).read_text() if key else ""}}))
for line in json.loads(os.environ["FAKE_EVENTS"]):
    print(json.dumps(line), flush=True)
"""


def said(text: str, session: str = "ses_1") -> dict[str, Any]:
    return {"type": "text", "sessionID": session, "part": {"type": "text", "text": text}}


def finish(reason: str) -> dict[str, Any]:
    return {"type": "step_finish", "sessionID": "ses_1", "part": {"reason": reason}}


@pytest.fixture
def play(monkeypatch, tmp_path):
    program = tmp_path / "opencode"
    program.write_text(FAKE_RUN.format(python=sys.executable))
    program.chmod(0o755)
    monkeypatch.setattr(opencode, "HOME", tmp_path / "home")
    monkeypatch.setattr(opencode, "program", lambda: program)
    monkeypatch.setenv("FAKE_LOG", str(tmp_path / "fake.json"))
    monkeypatch.delenv("CODER_LLM_BASE_URL", raising=False)
    monkeypatch.setenv("CODER_LLM_PROVIDER", "gemini")
    monkeypatch.setenv("CODER_LLM_API_KEY", "key-gemini")
    monkeypatch.setenv("CODER_LLM_MODEL", "gemini-test")
    monkeypatch.setenv("CODER_TOKEN", "coder-secret")
    monkeypatch.setenv("GH_TOKEN", "gh-token")

    async def run(lines: list[dict[str, Any]], **kwargs: Any) -> tuple[list[Any], dict[str, Any]]:
        monkeypatch.setenv("FAKE_EVENTS", json.dumps(lines))
        given = {"prompt": "Fix it.", "cwd": str(tmp_path), "resume": "", **kwargs}
        events = [item async for item in opencode.run_turn(**given)]
        return events, json.loads((tmp_path / "fake.json").read_text())

    return run


async def test_a_turn_runs_on_the_provider_s_key_which_no_command_sees(play, tmp_path):
    events, seen = await play(
        [
            {"type": "step_start", "sessionID": "ses_1", "part": {}},
            {"type": "tool_use", "sessionID": "ses_1", "part": {"tool": "shell"}},
            finish("tool-calls"),
            said("PR opened."),
            finish("stop"),
        ],
        prompt="x" * 200_000,
        model="claude-opus-5-6",
        rules="House rules.",
    )
    assert events == [
        {"kind": "session", "text": "ses_1"},
        {"kind": "tool", "text": "shell"},
        {"kind": "said", "text": "PR opened."},
        {"kind": "result", "text": "", "is_error": False},
    ]
    assert seen["argv"][:2] == ["run", "--standalone"] and "--auto" in seen["argv"]
    # The names JOBS_MODEL_* has by default mean nothing to Gemini.
    assert seen["argv"][seen["argv"].index("-m") + 1] == "google/gemini-test"
    assert seen["prompt"] == "x" * 200_000 and Path(seen["cwd"]) == tmp_path.resolve()
    assert seen["config"]["enabled_providers"] == ["google"]
    assert seen["config"]["permission"] == {"question": "deny"}
    assert seen["config"]["instructions"] == [str(tmp_path / "home" / "rules.md")]
    assert seen["key"] == "key-gemini" and (tmp_path / "home" / "key").stat().st_mode & 0o77 == 0
    environment = json.dumps(seen["env"])
    assert "key-gemini" not in environment and "coder-secret" not in environment
    assert seen["env"]["GH_TOKEN"] == "gh-token"


async def test_a_follow_up_resumes_and_a_server_of_the_user_s_is_reached(play, monkeypatch):
    monkeypatch.setenv("CODER_LLM_PROVIDER", "ollama")
    monkeypatch.setenv("CODER_LLM_API_KEY", "")
    monkeypatch.setenv("CODER_LLM_BASE_URL", "http://ollama.example:11434/v1")
    _, seen = await play([said("ok"), finish("stop")], resume="ses_1", model="qwen:30b")
    assert seen["argv"][-4:] == ["-m", "local/qwen:30b", "-s", "ses_1"]
    local = seen["config"]["provider"]["local"]
    assert local["options"] == {"baseURL": "http://ollama.example:11434/v1"}
    assert local["npm"] == "@ai-sdk/openai-compatible" and local["models"] == {"qwen:30b": {}}


async def test_a_turn_that_fails_says_why(play):
    refused = {"type": "error", "error": {"type": "provider.auth", "message": "bad key"}}
    events, _ = await play([refused])
    assert events[-1] == {"kind": "result", "text": "OpenCode stopped: bad key", "is_error": True}

    # A provider that doesn't answer is tried only so many times.
    retry = {"type": "retry", "error": {"message": "ECONNREFUSED"}}
    lines = [{**retry, "attempt": n} for n in range(2, 9)]
    events, _ = await play([*lines, said("never read")])
    assert events == [
        {"kind": "result", "text": "OpenCode stopped: ECONNREFUSED", "is_error": True}
    ]
    events, _ = await play([lines[0], said("Back."), finish("stop")])
    assert events[-1]["is_error"] is False


async def test_without_a_key_or_a_model_the_job_says_what_to_set(play, monkeypatch):
    for name, value in (("CODER_LLM_API_KEY", ""), ("CODER_LLM_PROVIDER", "ollama")):
        monkeypatch.setenv(name, value)
        events = [e async for e in opencode.run_turn("Fix it.", ".", "")]
        assert events == [{"kind": "result", "text": opencode.NOT_SET, "is_error": True}]


def test_opencode_is_pinned_to_its_github_release():
    assert set(OPENCODE.downloads) == {"linux-x64", "linux-arm64"}
    for key, download in OPENCODE.downloads.items():
        assert download.url == (
            "https://github.com/anomalyco/opencode/releases/download/"
            f"v{OPENCODE.version}/opencode-{key}.tar.gz"
        )
        assert re.fullmatch(r"[0-9a-f]{64}", download.sha256)
        assert re.fullmatch(r"[0-9a-f]{64}", download.program_sha256)


HAS = [
    ({"claude": "t", "openai": "k", "llm": "k"}, "claude"),
    ({"openai": "k", "llm": "k"}, "codex"),
    ({"engine": "chatgpt-subscription"}, "codex"),
    ({"llm": "k"}, "opencode"),
    ({"url": "http://ollama.example/v1"}, "opencode"),
    ({}, "claude"),
    ({"asked": "opencode", "claude": "t"}, "opencode"),
]


@pytest.mark.parametrize(("has", "engine"), HAS)
def test_the_agent_and_the_coder_pick_the_same_engine(has, engine, monkeypatch, tmp_path):
    monkeypatch.setattr(remote_control, "CONFIG", tmp_path)
    in_coder = {
        "asked": "CODER_ENGINE",
        "claude": "CLAUDE_CODE_OAUTH_TOKEN",
        "openai": "CODEX_API_KEY",
        "engine": "CODER_AGENT_ENGINE",
        "llm": "CODER_LLM_API_KEY",
        "url": "CODER_LLM_BASE_URL",
    }
    assert coder.engine_of({in_coder[k]: v for k, v in has.items()}) == engine
    in_env = {
        "asked": "JOBS_ENGINE",
        "claude": "CLAUDE_CODE_OAUTH_TOKEN",
        "openai": "JOBS_OPENAI_API_KEY",
        "engine": "ENGINE",
        "llm": "JOBS_LLM_API_KEY",
        "url": "JOBS_LLM_BASE_URL",
    }
    settings = provider_env(
        monkeypatch,
        LLM_PROVIDER="openai",
        LLM_API_KEY="k",
        LLM_MODEL="m",
        **{in_env[k]: v for k, v in has.items()},
    )
    assert settings.jobs_engine == engine
    assert settings.jobs_model_normal.startswith("claude-") == (engine == "claude")


def test_the_compose_file_hands_over_what_the_choice_needs():
    text = (Path(__file__).resolve().parents[1] / "compose/coder.yml").read_text()
    for name, setting in {
        "CODER_ENGINE": "JOBS_ENGINE",
        "CODER_AGENT_ENGINE": "ENGINE",
        opencode.PROVIDER: "JOBS_LLM_PROVIDER",
        opencode.API_KEY: "JOBS_LLM_API_KEY",
        opencode.BASE_URL: "JOBS_LLM_BASE_URL",
        opencode.MODEL: "JOBS_LLM_MODEL",
    }.items():
        assert f"      {name}: ${{{setting}:-}}\n" in text


def test_with_a_claude_login_kept_on_the_volume_claude_code_stays(monkeypatch, tmp_path):
    monkeypatch.setattr(remote_control, "CONFIG", tmp_path)
    (tmp_path / ".credentials.json").write_text("{}")
    assert coder.engine_of({"CODER_AGENT_ENGINE": "chatgpt-subscription"}) == "claude"


def test_with_opencode_the_coder_runs_its_jobs_through_it(client, monkeypatch):  # noqa: F811
    calls: list[tuple[str, str]] = []

    async def run_turn(prompt, cwd, resume, keep=None, *, model="", rules=""):
        calls.append((prompt, model))
        yield {"kind": "session", "text": "ses_9"}
        yield {"kind": "result", "text": "", "is_error": False}

    monkeypatch.setattr(coder, "ENGINE", coder.OPENCODE)
    monkeypatch.setattr(coder.opencode, "run_turn", run_turn)
    job = {"id": "ef56", "title": "Fix", "brief": "Go.", "model": "vendor/model-x:free"}
    assert client.post("/jobs", json=job, headers=AUTH).status_code == 200
    assert wait_until(client, "ef56", "idle")["session"] == "ses_9"
    assert calls == [("Go.", "vendor/model-x:free")]
    flag = {**job, "id": "gh78", "model": "--print-logs"}
    assert client.post("/jobs", json=flag, headers=AUTH).status_code == 422


@pytest.mark.skipif(
    not os.environ.get("OPENCODE_BIN"), reason="OPENCODE_BIN: a real OpenCode, and a model server"
)
async def test_a_real_opencode(monkeypatch, tmp_path):
    """OPENCODE_BIN, CODER_LLM_BASE_URL and CODER_LLM_MODEL set by hand."""
    monkeypatch.setattr(opencode, "HOME", tmp_path / "home")
    monkeypatch.setattr(opencode, "program", lambda: Path(os.environ["OPENCODE_BIN"]))
    events = [e async for e in opencode.run_turn("Fix it.", str(tmp_path), "", rules="Be brief.")]
    print(events)
    assert events[0]["kind"] == "session" and events[-1]["is_error"] is False
    session = events[0]["text"]
    again = [e async for e in opencode.run_turn("And this.", str(tmp_path), session)]
    assert again[0]["text"] == session and again[-1]["is_error"] is False
