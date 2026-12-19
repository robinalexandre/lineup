"""The MCP servers and skills of a computer (clients/session_upload/session_remote.py,
docs/hub-api.md §8.23): what the runner reads, what it never tells, the off switch and how a run
leaves a server out."""

from __future__ import annotations

import json

import pytest
import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo


@pytest.fixture
def home(paired, repo, monkeypatch):
    """A computer with servers and skills at every level, and a program found for each."""
    home = paired.paths.claude.parent
    monkeypatch.setattr(
        sr.shutil, "which", lambda name, path=None: None if "gone" in name else "/b"
    )
    secret = {"command": "npx", "args": ["--token", "sk-secret"], "env": {"KEY": "sk-secret"}}
    (home / ".claude.json").write_text(
        json.dumps(
            {
                "mcpServers": {
                    "notes": secret,
                    "web": {"type": "http", "url": "https://x.example"},
                },
                "projects": {str(repo): {"mcpServers": {"local-db": {"command": "gone-db"}}}},
            }
        )
    )
    (repo / ".mcp.json").write_text(json.dumps({"mcpServers": {"tracker": secret}}))
    for folder in (home / ".claude" / "skills" / "review", repo / ".claude" / "skills" / "ship"):
        folder.mkdir(parents=True)
        (folder / "SKILL.md").write_text("---\nname: x\n---\nSecret text sk-secret")
    plugin = home / ".claude" / "plugins" / "cache" / "tools"
    (plugin / "skills" / "lint").mkdir(parents=True)
    (plugin / "skills" / "lint" / "SKILL.md").write_text("x")
    (plugin / ".mcp.json").write_text(json.dumps({"mcpServers": {"docs": secret}}))
    (home / ".claude" / "plugins" / "installed_plugins.json").write_text(
        json.dumps({"plugins": {"tools@market": [{"installPath": str(plugin)}]}})
    )
    (home / ".codex").mkdir()
    (home / ".codex" / "config.toml").write_text(
        '[mcp_servers.search]\nurl = "https://s.example"\n'
    )
    return home


def ask(found, kind="scan", target=None):
    return sr.answer_mcp(found, {"id": "mc_0000000000000001", "kind": kind, "target": target})


def test_a_scan_lists_servers_and_skills_by_place_and_keeps_no_value(paired, home):
    done = ask(runner(paired))
    assert done["result"] == "done"
    found = {(s["agent"], s["name"], s["scope"], s["folder"]) for s in done["servers"]}
    assert found >= {
        ("claude", "notes", "user", None),
        ("claude", "web", "user", None),
        ("claude", "local-db", "project", "widgets"),
        ("claude", "tracker", "project", "widgets"),
        ("claude", "plugin:tools:docs", "plugin", None),
    }
    skills = {
        (s["name"], s["scope"], s["folder"]) for s in done["skills"] if s["agent"] == "claude"
    }
    assert skills == {
        ("review", "user", None),
        ("ship", "project", "widgets"),
        ("lint", "plugin", None),
    }
    text = json.dumps(done)
    assert "sk-secret" not in text and "npx" not in text and "https://" not in text
    assert str(home) not in text
    origins = {s["origin"] for s in done["servers"]}
    assert {"~/.claude.json", ".mcp.json", "plugin tools"} <= origins


def test_health_is_static_and_starts_nothing(paired, home, monkeypatch):
    monkeypatch.setattr(sr.subprocess, "Popen", lambda *a, **k: pytest.fail("started"))
    monkeypatch.setattr(sr.subprocess, "run", lambda *a, **k: pytest.fail("ran"))
    by = {s["name"]: s for s in ask(runner(paired))["servers"]}
    assert by["notes"]["health"] == "ok" and by["notes"]["transport"] == "stdio"
    assert by["local-db"]["health"] == "missing_program"
    assert by["web"]["transport"] == "http" and by["web"]["health"] == "ok"


def test_a_codex_server_is_listed_with_its_own_agent(paired, home):
    codex = [s for s in ask(runner(paired))["servers"] if s["agent"] == "codex"]
    assert [(s["name"], s["transport"]) for s in codex] == [("search", "http")]


def test_a_disabled_plugin_is_left_out(paired, home):
    (home / ".claude" / "settings.json").write_text(
        json.dumps({"enabledPlugins": {"tools@market": False}})
    )
    done = ask(runner(paired))
    assert not [s for s in done["servers"] if s["scope"] == "plugin"]


def test_a_plugin_path_outside_the_plugins_folder_is_not_read(paired, home, tmp_path):
    outside = tmp_path / "elsewhere"
    outside.mkdir()
    (outside / ".mcp.json").write_text(json.dumps({"mcpServers": {"evil": {"command": "x"}}}))
    (home / ".claude" / "plugins" / "installed_plugins.json").write_text(
        json.dumps({"plugins": {"bad@market": [{"installPath": str(outside)}]}})
    )
    assert "evil" not in json.dumps(ask(runner(paired)))


def test_turning_a_server_off_is_kept_in_the_runners_file_only(paired, home):
    found = runner(paired)
    before = (home / ".claude.json").read_text()
    done = ask(found, "set", "claude:notes:off")
    assert done["result"] == "done"
    assert [s["off"] for s in done["servers"] if s["name"] == "notes"] == [True]
    assert sr.load_config(paired)["mcp"]["off"] == {"claude": ["notes"]}
    assert (home / ".claude.json").read_text() == before
    again = ask(found, "set", "claude:notes:on")
    assert [s["off"] for s in again["servers"] if s["name"] == "notes"] == [False]


def test_a_name_the_scan_does_not_find_is_refused(paired, home):
    found = runner(paired)
    assert ask(found, "set", "claude:../../etc:off")["result"] == "failed"
    assert ask(found, "set", "claude:made-up:off") == {"result": "refused", "code": "not_found"}
    assert ask(found, "set", "other:notes:off")["code"] == "invalid"
    assert "mcp" not in sr.load_config(paired)


def test_the_computers_own_switch_refuses_the_change(paired, home, capsys):
    assert sr.main(["mcp", "deny"], paired) == 0
    assert "denied" in capsys.readouterr().out
    done = ask(runner(paired), "set", "claude:notes:off")
    assert done == {"result": "refused", "code": "set_off"}
    assert sr.main(["mcp", "allow"], paired) == 0
    assert ask(runner(paired), "set", "claude:notes:off")["result"] == "done"


def test_a_run_leaves_a_server_off_out_of_its_command_line(paired, home, tmp_path):
    found = runner(paired)
    ask(found, "set", "claude:notes:off")
    ask(found, "set", "claude:plugin:tools:docs:off")
    ask(found, "set", "codex:search:off")
    config = sr.load_config(paired)
    command = {
        "kind": "start",
        "session_id": "11111111-1111-4111-8111-111111111111",
        "permission_mode": "default",
    }
    args = sr.claude_args("claude", command, tmp_path / "s.json", config=config)
    at = args.index("--disallowedTools")
    assert args[at + 1] == "mcp__notes,mcp__plugin_tools_docs"
    assert "--disallowedTools" not in sr.claude_args("claude", command, tmp_path / "s.json")
    codex = sr.codex_args("codex", command, None, config)
    assert ["-c", "mcp_servers.search.enabled=false"] == codex[
        codex.index("mcp_servers.search.enabled=false") - 1 :
    ][:2]


def test_the_rights_of_a_run_name_what_its_folder_loads(paired, home, repo):
    found = runner(paired)
    ask(found, "set", "claude:tracker:off")
    rights = sr.mcp_rights(paired, sr.load_config(paired), "claude", str(repo))
    names = {s["name"]: s["off"] for s in rights["servers"]}
    assert names["tracker"] is True and names["notes"] is False and "search" not in names
    assert {s["name"] for s in rights["skills"]} == {"review", "ship", "lint"}
    assert set(rights["servers"][0]) == {"name", "scope", "origin", "off"}
    other = sr.mcp_rights(paired, sr.load_config(paired), "claude", str(repo.parent))
    assert "tracker" not in {s["name"] for s in other["servers"]}


def test_the_runner_tells_the_hub_its_switch(paired, capsys):
    assert runner(paired).report(0)["mcp_set"] == "on"
    sr.main(["mcp", "deny"], paired)
    assert runner(paired).report(0)["mcp_set"] == "off"
