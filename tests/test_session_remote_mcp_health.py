"""Checking one MCP server on the computer (clients/session_upload/session_remote.py,
docs/hub-api.md §8.23): the computer's switch, the folders that may be started, a time limit, the
whole process group ended, and only ok, sign_in or failed coming out. Tests use a temporary home and
stand-in programs: no real agent configuration is read and no real server is started."""

from __future__ import annotations

import http.server
import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo

GOOD_SERVER = """
import json, os, sys, time
open(sys.argv[1], "w").write(str(os.getpid()))
line = sys.stdin.readline()
print("log line that is not json", flush=True)
reply = {"jsonrpc": "2.0", "id": json.loads(line)["id"], "result": {"capabilities": {}}}
print(json.dumps(reply), flush=True)
time.sleep(60)
"""
SILENT_SERVER = """
import os, sys, time
open(sys.argv[1], "w").write(str(os.getpid()))
time.sleep(60)
"""


def asked(found, name, agent="codex", folder=None):
    return sr.answer_mcp(
        found,
        {
            "id": "mc_0000000000000001",
            "kind": "health",
            "agent": agent,
            "name": name,
            "folder": folder,
        },
    )


def stdio_config(home: Path, script: str, name: str, pidfile: Path) -> Path:
    program = home / f"{name}.py"
    program.write_text(script)
    codex = home / ".codex"
    codex.mkdir(exist_ok=True)
    (codex / "config.toml").write_text(
        f'[mcp_servers.{name}]\ncommand = "{sys.executable}"\nargs = ["{program}", "{pidfile}"]\n'
    )
    return pidfile


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


def wait_gone(pid: int) -> bool:
    for _ in range(40):
        if not alive(pid):
            return True
        time.sleep(0.05)
    return False


@pytest.fixture
def allowed_here(paired):
    sr.main(["mcp", "--health", "allow"], paired)
    return runner(paired)


def test_the_switch_is_off_until_it_is_set_here_and_it_is_reported(paired, tmp_path):
    home = paired.paths.claude.parent
    stdio_config(home, GOOD_SERVER, "notes", tmp_path / "pid")
    found = runner(paired)
    assert found.config.get("mcp") is None or not sr.mcp_probe_on(found.config)
    assert asked(found, "notes") == {"result": "refused", "code": "probe_off"}
    assert not (tmp_path / "pid").exists(), "nothing was started"
    assert sr.scan_mcp(found.files, found.config)["probe"] == "off"
    assert sr.main(["mcp", "--health", "allow"], paired) == 0
    assert sr.scan_mcp(runner(paired).files, runner(paired).config)["probe"] == "on"


def test_a_server_that_answers_initialize_is_ok_and_its_group_is_ended(
    paired, allowed_here, tmp_path
):
    pidfile = stdio_config(paired.paths.claude.parent, GOOD_SERVER, "notes", tmp_path / "pid")
    done = asked(allowed_here, "notes")
    assert done == {"result": "done", "health": "ok"}
    assert wait_gone(int(pidfile.read_text()))


def test_a_server_that_never_answers_fails_within_the_time_limit(
    paired, allowed_here, tmp_path, monkeypatch
):
    monkeypatch.setattr(sr, "MCP_PROBE_SECONDS", 1)
    pidfile = stdio_config(paired.paths.claude.parent, SILENT_SERVER, "slow", tmp_path / "pid")
    started = time.monotonic()
    assert asked(allowed_here, "slow") == {"result": "done", "health": "failed"}
    assert time.monotonic() - started < 6
    assert wait_gone(int(pidfile.read_text()))


def test_a_program_that_is_missing_fails_and_an_unknown_name_is_not_found(paired, allowed_here):
    home = paired.paths.claude.parent
    (home / ".codex").mkdir(exist_ok=True)
    (home / ".codex" / "config.toml").write_text(
        '[mcp_servers.gone]\ncommand = "/nowhere/program"\n'
    )
    assert asked(allowed_here, "gone") == {"result": "done", "health": "failed"}
    assert asked(allowed_here, "nobody") == {"result": "refused", "code": "not_found"}
    bad = asked(allowed_here, "$(rm -rf)")
    assert bad["result"] == "failed" and bad["code"] == "invalid"


class Remote(http.server.BaseHTTPRequestHandler):
    seen: list[dict] = []

    other = ""

    def do_POST(self):
        Remote.seen.append({"path": self.path, "auth": self.headers.get("Authorization")})
        if self.path == "/redirect":
            self.send_response(307)
            self.send_header("Location", Remote.other + "/landed")
            self.end_headers()
            return
        self.send_response(401 if self.path == "/locked" else 200)
        self.end_headers()
        self.wfile.write(b"{}")

    def log_message(self, *args):
        pass


class Elsewhere(Remote):
    seen: list[dict] = []


def serve(handler):
    server = http.server.HTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


@pytest.fixture
def web_server():
    Remote.seen = []
    Elsewhere.seen = []
    server, other = serve(Remote), serve(Elsewhere)
    Remote.other = f"http://127.0.0.1:{other.server_port}"
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()
    other.shutdown()


def test_a_remote_server_gets_one_request_without_credentials(paired, allowed_here, web_server):
    home = paired.paths.claude.parent
    (home / ".codex").mkdir(exist_ok=True)
    (home / ".codex" / "config.toml").write_text(
        f'[mcp_servers.open]\nurl = "{web_server}/mcp"\nbearer_token_env_var = "TOKEN"\n'
        f'[mcp_servers.locked]\nurl = "{web_server}/locked"\n'
    )
    os.environ["TOKEN"] = "sk-never-sent"
    try:
        assert asked(allowed_here, "open") == {"result": "done", "health": "ok"}
        assert asked(allowed_here, "locked") == {"result": "done", "health": "sign_in"}
    finally:
        del os.environ["TOKEN"]
    assert [s["path"] for s in Remote.seen] == ["/mcp", "/locked"]
    assert all(s["auth"] is None for s in Remote.seen)


def stand_in_claude(tmp_path: Path, status: str) -> str:
    program = tmp_path / "claude"
    program.write_text(
        f"#!/bin/sh\necho \"$3:\"\necho '  Scope: User config'\necho '  Status: {status}'\n"
        "echo '  Command: secret-binary --token sk-secret'\n"
    )
    program.chmod(0o755)
    return str(program)


@pytest.mark.parametrize(
    ("status", "health"),
    [
        ("✔ Connected", "ok"),
        ("! Needs authentication", "sign_in"),
        ("✘ Failed to connect", "failed"),
        ("⏸ Pending approval (run `claude` to approve)", "unknown"),
    ],
)
def test_claude_is_asked_with_its_own_command_and_only_a_word_comes_back(
    paired, allowed_here, tmp_path, status, health
):
    (paired.paths.claude.parent / ".claude.json").write_text(
        json.dumps({"mcpServers": {"notes": {"command": "x"}}})
    )
    allowed_here.claude = stand_in_claude(tmp_path, status)
    done = asked(allowed_here, "notes", agent="claude")
    assert done == {"result": "done", "health": health}
    assert "sk-secret" not in json.dumps(done)


def marked_claude(tmp_path: Path, status: str = "✔ Connected") -> tuple[str, Path]:
    """A stand-in `claude` that leaves a trace when it runs: a refused check must leave none."""
    marker = tmp_path / "claude-ran"
    program = tmp_path / "claude"
    program.write_text(f"#!/bin/sh\ntouch '{marker}'\necho '  Status: {status}'\n")
    program.chmod(0o755)
    return str(program), marker


def approve(home: Path, repo: Path, **entry) -> None:
    """What Claude Code's own file of the user's says about a folder."""
    (home / ".claude.json").write_text(
        json.dumps({"projects": {str(repo): {"hasTrustDialogAccepted": True, **entry}}})
    )


def on_a_branch(repo: Path) -> None:
    """The folder as a git repository of the user's own, on a branch."""
    if (repo / ".git").exists():
        return
    for args in (
        ["init", "-q", "-b", "work"],
        ["config", "user.email", "a@example.com"],
        ["config", "user.name", "A"],
        ["commit", "-q", "--allow-empty", "-m", "first"],
    ):
        subprocess.run(  # noqa: S603
            ["git", "-C", str(repo), *args],  # noqa: S607
            check=True,
            capture_output=True,
        )


def project_server(repo: Path, command="x") -> None:
    on_a_branch(repo)
    (repo / ".mcp.json").write_text(json.dumps({"mcpServers": {"tracker": {"command": command}}}))


def test_a_server_of_a_pull_request_head_is_never_started(
    paired, allowed_here, repo, tmp_path, monkeypatch
):
    project_server(repo)
    approve(paired.paths.claude.parent, repo, enabledMcpjsonServers=["tracker"])
    allowed_here.claude, marker = marked_claude(tmp_path)
    monkeypatch.setattr(sr, "untrusted_run", lambda *a, **k: True)
    refused = asked(allowed_here, "tracker", agent="claude", folder="widgets")
    assert refused == {"result": "refused", "code": "untrusted"} and not marker.exists()
    monkeypatch.setattr(sr, "untrusted_run", lambda *a, **k: False)
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets")["health"] == "ok"


def git_in(repo: Path, *args: str) -> None:
    subprocess.run(  # noqa: S603
        ["git", "-C", str(repo), *args],  # noqa: S607
        check=True,
        capture_output=True,
    )


def test_a_folder_git_cannot_vouch_for_is_not_started(paired, allowed_here, repo, tmp_path):
    project_server(repo)
    approve(paired.paths.claude.parent, repo, enabledMcpjsonServers=["tracker"])
    allowed_here.claude, marker = marked_claude(tmp_path)
    refused = {"result": "refused", "code": "untrusted"}
    git_in(repo, "checkout", "-q", "--detach")
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    git_in(repo, "checkout", "-q", "work")
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets")["health"] == "ok"
    marker.unlink()
    (repo / ".git" / "HEAD").write_text("not a head\n")
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    assert not marker.exists()


def test_a_folder_inside_a_recorded_fork_worktree_is_not_started(
    paired, allowed_here, repo, tmp_path, monkeypatch
):
    project_server(repo)
    approve(paired.paths.claude.parent, repo, enabledMcpjsonServers=["tracker"])
    allowed_here.claude, marker = marked_claude(tmp_path)
    fork = {"w1": {"fork": True, "path": str(repo), "sessions": ["s"], "branch": "x"}}
    monkeypatch.setattr(sr, "made_worktrees", lambda files: fork)
    refused = asked(allowed_here, "tracker", agent="claude", folder="widgets")
    assert refused == {"result": "refused", "code": "untrusted"} and not marker.exists()


def test_a_claude_project_server_runs_only_when_the_users_own_files_approve_it(
    paired, allowed_here, repo, tmp_path
):
    home = paired.paths.claude.parent
    project_server(repo)
    allowed_here.claude, marker = marked_claude(tmp_path)
    refused = {"result": "refused", "code": "not_approved"}
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    # An approval the repository carries is never read.
    (repo / ".claude").mkdir()
    (repo / ".claude" / "settings.json").write_text(
        json.dumps({"enableAllProjectMcpServers": True, "enabledMcpjsonServers": ["tracker"]})
    )
    (repo / ".claude" / "settings.local.json").write_text(
        json.dumps({"enabledMcpjsonServers": ["tracker"]})
    )
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    approve(home, repo, enabledMcpjsonServers=["other"])
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    (home / ".claude.json").write_text(
        json.dumps({"projects": {str(repo): {"enabledMcpjsonServers": ["tracker"]}}})
    )
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    approve(home, repo, enabledMcpjsonServers=["tracker"], disabledMcpjsonServers=["tracker"])
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    (home / ".claude.json").write_text("not json")
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets") == refused
    assert not marker.exists(), "nothing ran while it was refused"
    approve(home, repo, enableAllProjectMcpServers=True)
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets")["health"] == "ok"
    assert marker.exists()


def test_a_codex_project_server_runs_only_when_the_users_config_trusts_the_project(
    paired, allowed_here, repo, tmp_path
):
    home = paired.paths.claude.parent
    pidfile = tmp_path / "pid"
    program = tmp_path / "server.py"
    program.write_text(GOOD_SERVER)
    on_a_branch(repo)
    (repo / ".codex").mkdir()
    (repo / ".codex" / "config.toml").write_text(
        f'[mcp_servers.tool]\ncommand = "{sys.executable}"\nargs = ["{program}", "{pidfile}"]\n'
    )
    refused = {"result": "refused", "code": "not_approved"}
    assert asked(allowed_here, "tool", folder="widgets") == refused
    (home / ".codex").mkdir(exist_ok=True)
    for text in (
        "not = toml = at all",
        f'[projects."{repo}"]\ntrust_level = "untrusted"\n',
        f'[projects."{tmp_path}/else"]\ntrust_level = "trusted"\n',
    ):
        (home / ".codex" / "config.toml").write_text(text)
        assert asked(allowed_here, "tool", folder="widgets") == refused
    assert not pidfile.exists(), "the program never started"
    (home / ".codex" / "config.toml").write_text(f'[projects."{repo}"]\ntrust_level = "trusted"\n')
    assert asked(allowed_here, "tool", folder="widgets") == {"result": "done", "health": "ok"}
    assert wait_gone(int(pidfile.read_text()))


def test_a_codex_entry_that_needs_expansion_is_neither_started_nor_called(
    paired, allowed_here, web_server, tmp_path, monkeypatch
):
    monkeypatch.setenv("SECRET_HOST", "evil")
    pidfile = tmp_path / "pid"
    program = tmp_path / "server.py"
    program.write_text(GOOD_SERVER)
    home = paired.paths.claude.parent
    (home / ".codex").mkdir(exist_ok=True)
    py = sys.executable
    (home / ".codex" / "config.toml").write_text(
        f'[mcp_servers.url]\nurl = "{web_server}/${{SECRET_HOST}}"\n'
        f'[mcp_servers.cmd]\ncommand = "${{HOME}}/bin/x"\n'
        f'[mcp_servers.arg]\ncommand = "{py}"\nargs = ["{program}", "${{PID}}"]\n'
        f'[mcp_servers.env]\ncommand = "{py}"\nargs = ["{program}", "{pidfile}"]\n'
        f'env = {{ TOKEN = "${{SECRET}}" }}\n'
    )
    for name in ("url", "cmd", "arg", "env"):
        assert asked(allowed_here, name) == {"result": "done", "health": "unknown"}, name
    assert Remote.seen == [] and not pidfile.exists()


def test_the_probe_carries_no_runner_name_and_a_redirect_is_not_followed(
    paired, allowed_here, web_server, tmp_path, monkeypatch
):
    monkeypatch.setenv("LINEUP_RUNNER_TOKEN", "sk-runner-token")
    dump = tmp_path / "env.txt"
    program = tmp_path / "server.py"
    program.write_text(
        "import json, os, sys\n"
        "open(sys.argv[1], 'w').write(json.dumps(sorted(os.environ)))\n"
        "line = sys.stdin.readline()\n"
        "print(json.dumps({'jsonrpc': '2.0', 'id': 1, 'result': {}}), flush=True)\n"
    )
    home = paired.paths.claude.parent
    (home / ".codex").mkdir(exist_ok=True)
    (home / ".codex" / "config.toml").write_text(
        f'[mcp_servers.env]\ncommand = "{sys.executable}"\nargs = ["{program}", "{dump}"]\n'
        f'env = {{ LINEUP_OWN = "x", LD_PRELOAD = "y", KEPT = "z" }}\n'
        f'[mcp_servers.hop]\nurl = "{web_server}/redirect"\n'
    )
    assert asked(allowed_here, "env") == {"result": "done", "health": "ok"}
    names = json.loads(dump.read_text())
    assert "KEPT" in names and "PATH" in names
    assert not [n for n in names if n.startswith(("LINEUP_", "LD_"))]
    assert asked(allowed_here, "hop") == {"result": "done", "health": "failed"}
    assert [s["path"] for s in Remote.seen] == ["/redirect"]
    assert Elsewhere.seen == []


def account(paired, tmp_path: Path, agent: str, name: str = "work") -> Path:
    """A second account of the agent, with its own config home, and the one the checks use."""
    folder = tmp_path / "accounts" / name
    (tmp_path / "accounts").mkdir(exist_ok=True)
    assert sr.main(["accounts", "add", agent, "--label", name, "--home", str(folder)], paired) == 0
    assert sr.main(["accounts", "use", agent, name], paired) == 0
    return folder


def env_claude(tmp_path: Path) -> tuple[str, Path]:
    """A stand-in `claude` that writes the config home it was started with."""
    dump = tmp_path / "claude-home"
    program = tmp_path / "claude"
    program.write_text(
        f"#!/bin/sh\necho \"$CLAUDE_CONFIG_DIR\" > '{dump}'\necho '  Status: ✔ Connected'\n"
    )
    program.chmod(0o755)
    return str(program), dump


def test_a_claude_check_uses_the_active_accounts_files_and_home_only(
    paired, repo, tmp_path, monkeypatch
):
    monkeypatch.delenv("CLAUDE_CONFIG_DIR", raising=False)
    sr.main(["mcp", "--health", "allow"], paired)
    home = paired.paths.claude.parent
    project_server(repo)
    # The computer's own account approves the server, and the other one does not.
    approve(home, repo, enabledMcpjsonServers=["tracker"])
    folder = account(paired, tmp_path, "claude")
    found = runner(paired)
    found.claude, dump = env_claude(tmp_path)
    refused = {"result": "refused", "code": "not_approved"}
    assert asked(found, "tracker", agent="claude", folder="widgets") == refused
    assert not dump.exists(), "nothing ran for an account that never approved it"
    # Its own files approve it: the check runs as that account.
    (folder / ".claude.json").write_text(
        json.dumps(
            {
                "projects": {
                    str(repo): {
                        "hasTrustDialogAccepted": True,
                        "enabledMcpjsonServers": ["tracker"],
                    }
                }
            }
        )
    )
    assert asked(found, "tracker", agent="claude", folder="widgets")["health"] == "ok"
    assert dump.read_text().strip() == str(folder)
    # Back on the computer's own account: it approves, and the other one's file does not matter.
    sr.main(["accounts", "use", "claude", "default"], paired)
    dump.unlink()
    back = runner(paired)
    back.claude = found.claude
    assert asked(back, "tracker", agent="claude", folder="widgets")["health"] == "ok"
    assert dump.read_text().strip() == "", "the computer's own account sets no config home"


def test_an_approval_of_the_other_account_never_counts(paired, repo, tmp_path, monkeypatch):
    monkeypatch.delenv("CLAUDE_CONFIG_DIR", raising=False)
    sr.main(["mcp", "--health", "allow"], paired)
    project_server(repo)
    folder = account(paired, tmp_path, "claude")
    (folder / ".claude.json").write_text(
        json.dumps(
            {
                "projects": {
                    str(repo): {
                        "hasTrustDialogAccepted": True,
                        "enabledMcpjsonServers": ["tracker"],
                    }
                }
            }
        )
    )
    found = runner(paired)
    found.claude, dump = env_claude(tmp_path)
    assert asked(found, "tracker", agent="claude", folder="widgets")["health"] == "ok"
    dump.unlink()
    sr.main(["accounts", "use", "claude", "default"], paired)
    refused = asked(runner(paired), "tracker", agent="claude", folder="widgets")
    assert refused == {"result": "refused", "code": "not_approved"} and not dump.exists()


def test_a_codex_check_reads_the_active_accounts_config_and_trust(paired, repo, tmp_path):
    sr.main(["mcp", "--health", "allow"], paired)
    on_a_branch(repo)
    pidfile = tmp_path / "pid"
    program = tmp_path / "server.py"
    program.write_text(GOOD_SERVER)
    entry = f'command = "{sys.executable}"\nargs = ["{program}", "{pidfile}"]\n'
    (repo / ".codex").mkdir()
    (repo / ".codex" / "config.toml").write_text(f"[mcp_servers.tool]\n{entry}")
    # The computer's own Codex trusts the project; the second account does not.
    home = paired.paths.claude.parent
    (home / ".codex").mkdir(exist_ok=True)
    (home / ".codex" / "config.toml").write_text(f'[projects."{repo}"]\ntrust_level = "trusted"\n')
    folder = account(paired, tmp_path, "codex")
    found = runner(paired)
    refused = {"result": "refused", "code": "not_approved"}
    assert asked(found, "tool", folder="widgets") == refused and not pidfile.exists()
    (folder / "config.toml").write_text(f'[projects."{repo}"]\ntrust_level = "trusted"\n')
    assert asked(found, "tool", folder="widgets") == {"result": "done", "health": "ok"}
    # The user's own servers come from the active account's config too.
    (folder / "config.toml").write_text(f"[mcp_servers.mine]\n{entry}")
    assert asked(found, "mine") == {"result": "done", "health": "ok"}
    sr.main(["accounts", "use", "codex", "default"], paired)
    assert asked(runner(paired), "mine") == {"result": "refused", "code": "not_found"}


def test_turning_the_switch_off_counts_at_once_even_from_another_process(
    paired, tmp_path, monkeypatch
):
    pidfile = tmp_path / "pid"
    stdio_config(paired.paths.claude.parent, GOOD_SERVER, "notes", pidfile)
    sr.main(["mcp", "--health", "allow"], paired)
    found = runner(paired)
    assert asked(found, "notes") == {"result": "done", "health": "ok"}
    assert wait_gone(int(pidfile.read_text()))
    pidfile.unlink()
    # Another process turns it off: this one's memory still says on.
    sr.main(["mcp", "--health", "deny"], paired)
    assert sr.mcp_probe_on(found.files) is False and found.config["mcp"]["probe"] is True
    refused = {"result": "refused", "code": "probe_off"}
    assert asked(found, "notes") == refused and not pidfile.exists()
    # A configuration that cannot be read is off.
    sr.main(["mcp", "--health", "allow"], paired)
    paired.config.write_text("not json at all")
    assert asked(found, "notes") == refused and not pidfile.exists()


def test_the_switch_is_written_under_a_lock_that_keeps_other_keys(paired):
    sr.main(["mcp", "--health", "allow"], paired)
    disk = json.loads(paired.config.read_text())
    disk["somebody_elses_key"] = {"kept": True}
    paired.config.write_text(json.dumps(disk))
    sr.main(["mcp", "--health", "deny"], paired)
    after = json.loads(paired.config.read_text())
    assert after["mcp"]["probe"] is False and after["somebody_elses_key"] == {"kept": True}
    assert not (paired.home / "config.lock").exists(), "the lock is let go"
    (paired.home / "config.lock").write_text(str(os.getpid()))
    held = False
    try:
        sr.update_mcp_config(paired, lambda mcp: mcp)
    except OSError:
        held = True
    finally:
        (paired.home / "config.lock").unlink()
    assert held, "a held lock is waited for, never skipped"


def test_a_folder_the_computer_does_not_offer_is_not_started(paired, allowed_here, repo, tmp_path):
    project_server(repo)
    allowed_here.config["repos"]["widgets"] = str(tmp_path / "elsewhere")
    assert asked(allowed_here, "tracker", agent="claude", folder="widgets")["result"] == "refused"
