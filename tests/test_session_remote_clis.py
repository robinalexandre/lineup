"""The agents' programs on the computer (clients/session_upload/session_remote.py, docs/hub-api.md
§8.18): what the runner asks of them, the switch for updating them, the checks and the log."""

from __future__ import annotations

import json

import pytest
import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo


@pytest.fixture
def said(monkeypatch):
    """The commands the runner ran, each answered from a table by its arguments."""
    ran: list[list[str]] = []
    answers = {
        ("--version",): (0, "2.1.5 (Claude Code)"),
        ("auth", "status"): (0, json.dumps({"loggedIn": True, "email": "me@example.com"})),
        ("login", "status"): (1, "Not logged in"),
        ("update",): (0, "Updated"),
    }

    def fake(argv, seconds):
        ran.append(argv)
        assert seconds > 0
        if argv[1] == "view":
            return 0, "2.2.0\n"
        return answers.get(tuple(argv[1:]), (127, ""))

    monkeypatch.setattr(sr, "cli_exec", fake)
    monkeypatch.setattr(sr, "installed", lambda program: True)
    monkeypatch.setattr(sr.shutil, "which", lambda name, path=None: f"/bin/{name}")
    return ran, answers


def ask(found, kind, target=None):
    return sr.answer_cli(found, {"id": "cl_0000000000000001", "kind": kind, "target": target})


def test_a_scan_says_version_latest_and_a_yes_or_no_for_sign_in(paired, said):
    found = runner(paired)
    claude, codex, *_ = ask(found, "scan")["clis"]
    assert claude["id"] == "claude" and claude["version"] == "2.1.5"
    assert claude["latest"] == "2.2.0" and claude["outdated"] is True
    assert claude["signed_in"] is True and claude["can_update"] is True
    assert codex["signed_in"] is False and codex["can_update"] is False
    assert "email" not in json.dumps(ask(found, "scan"))


def test_a_program_that_is_not_here_is_only_marked_so(paired, said, monkeypatch):
    monkeypatch.setattr(sr, "installed", lambda program: False)
    claude, *_ = ask(runner(paired), "scan")["clis"]
    assert claude["installed"] is False and claude["version"] is None
    assert claude["signed_in"] is None and said[0] == []


def test_every_command_is_a_fixed_argv_with_the_program_first(paired, said):
    ask(runner(paired), "scan")
    known = [["--version"], ["auth", "status"], ["login", "status"]]
    for argv in said[0]:
        assert argv[1:] in known or (argv[1] == "view" and argv[3:] == ["version"])


def test_the_update_is_refused_while_the_switch_is_off(paired, said):
    done = ask(runner(paired), "update", "claude")
    assert done == {"result": "refused", "code": "update_off"}
    assert ["update"] not in [a[1:] for a in said[0]]


def test_the_switch_allows_the_agents_own_update_and_only_that(paired, said, capsys):
    assert sr.main(["clis", "allow"], paired) == 0
    found = runner(paired)
    done = ask(found, "update", "claude")
    assert done["result"] == "done" and done["clis"][0]["id"] == "claude"
    assert ["update"] in [a[1:] for a in said[0]]
    assert ask(found, "update", "codex") == {"result": "refused", "code": "unsupported"}
    assert ask(found, "update", "rm -rf /")["code"] == "unsupported"
    assert sr.load_config(paired)["clis"] == {"update": True, "auto": False}
    assert sr.main(["clis", "deny"], paired) == 0
    assert ask(runner(paired), "update", "claude")["code"] == "update_off"


def test_an_update_waits_for_the_sessions_to_end(paired, said):
    sr.main(["clis", "allow"], paired)
    found = runner(paired)
    found.running = lambda: ["rc_1"]
    assert ask(found, "update", "claude") == {"result": "refused", "code": "busy"}


def test_a_failed_update_says_its_exit_code_and_nothing_else(paired, said, monkeypatch):
    sr.main(["clis", "allow"], paired)
    real = sr.cli_exec

    def failing(argv, seconds):
        return (3, "secret output") if argv[1:] == ["update"] else real(argv, seconds)

    monkeypatch.setattr(sr, "cli_exec", failing)
    done = ask(runner(paired), "update", "claude")
    assert done["result"] == "failed" and done["detail"] == "exit 3"
    assert "secret" not in json.dumps(done)


def test_the_poll_reports_the_switches(paired, said):
    sr.main(["clis", "allow", "--auto"], paired)
    body = runner(paired).report(0)
    assert body["cli_update"] == "on" and body["cli_auto"] == "on"
    assert tuple(int(p) for p in sr.VERSION.split(".")) >= (1, 16)


def test_the_checks_name_what_is_missing(paired, said, repo, monkeypatch):
    (repo / "package.json").write_text("{}")
    (repo / "pnpm-lock.yaml").write_text("")
    monkeypatch.setattr(
        sr.shutil, "which", lambda name, path=None: None if name == "pnpm" else f"/bin/{name}"
    )
    found = runner(paired)
    checks = {(c["id"], c["subject"]): c["status"] for c in ask(found, "doctor")["checks"]}
    assert checks[("git", None)] == "ok" and checks[("disk", None)] == "ok"
    assert checks[("agent_signed_in", "claude")] == "ok"
    assert checks[("agent_signed_in", "codex")] == "fail"
    assert checks[("tool", "widgets:node")] == "ok"
    assert checks[("tool", "widgets:pnpm")] == "fail"
    assert checks[("setup_script", "widgets")] == "warn"
    config = sr.load_config(paired)
    config["worktree_setup"] = {"widgets": {"script": "pnpm install"}}
    sr.save_config(paired, config)
    again = {(c["id"], c["subject"]): c["status"] for c in ask(runner(paired), "doctor")["checks"]}
    assert again[("setup_script", "widgets")] == "ok"


def test_the_log_hides_paths_addresses_and_tokens(paired, said):
    sr.log(paired, "pairing at /Users/me/.claude/session-upload for me@example.com")
    sr.log(paired, "token sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123 and C:\\Users\\me\\x")
    lines = ask(runner(paired), "log")["log"]
    text = "\n".join(lines)
    for secret in ("/Users/me", "me@example.com", "abcdefghijklmnop", "C:\\Users"):
        assert secret not in text
    assert "<path>" in text and "<email>" in text and "<secret>" in text


def test_the_daily_update_runs_only_with_auto_and_only_when_behind(paired, said):
    sr.main(["clis", "allow", "--auto"], paired)
    found = runner(paired)
    found.cli_auto_at -= sr.AUTO_UPDATE_EVERY + 1
    sr.auto_update_clis(found)
    assert ["update"] in [a[1:] for a in said[0]]
    assert "auto-update of claude: done" in found.files.log.read_text()
