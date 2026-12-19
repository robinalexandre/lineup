"""The runner starts a new branch from a base, or checks out a pull request's head branch."""

from __future__ import annotations

import subprocess
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import GIT_ID, command, runner, sr, with_origin

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo


def git(folder: Path | str, *args: str) -> str:
    done = subprocess.run(  # noqa: S603
        ["git", "-C", str(folder), *args],  # noqa: S607
        capture_output=True,
        text=True,
        check=True,
    )
    return done.stdout.strip()


def commit(folder: Path | str, name: str) -> str:
    Path(folder, name).write_text(name)
    git(folder, "add", name)
    git(folder, *GIT_ID, "commit", "-q", "-m", name)
    return git(folder, "rev-parse", "HEAD")


@pytest.fixture
def origin(repo, tmp_path):
    """The folder, a clone of a remote with main and a release branch ahead of it, the
    folder itself checked out on a third branch."""
    with_origin(repo, tmp_path)
    git(repo, "checkout", "-q", "-b", "release/1.2")
    git(repo, "push", "-q", "origin", "release/1.2")
    git(repo, "checkout", "-q", "-b", "elsewhere")
    return repo


def made(paired, **extra):
    return Path(sr.folder_for(runner(paired), command(**extra)))


def test_a_branch_starts_from_the_default_branch_not_from_the_checkout(paired, origin):
    path = made(paired, branch="feat/a", base={"kind": "default"})
    assert git(path, "rev-parse", "HEAD") == git(origin, "rev-parse", "origin/main")
    assert git(path, "rev-parse", "--abbrev-ref", "HEAD") == "feat/a"


def test_a_branch_starts_from_a_remote_branch(paired, origin):
    commit(origin, "ahead.txt")
    git(origin, "push", "-q", "origin", "elsewhere")
    path = made(paired, branch="feat/b", base={"kind": "branch", "ref": "origin/release/1.2"})
    assert git(path, "rev-parse", "HEAD") == git(origin, "rev-parse", "origin/release/1.2")
    assert not (path / "ahead.txt").exists()


def test_a_branch_starts_from_a_local_branch_and_from_a_commit(paired, origin):
    first = git(origin, "rev-parse", "origin/main")
    git(origin, "checkout", "-q", "-b", "local-only")
    tip = commit(origin, "local.txt")
    path = made(paired, branch="feat/c", base={"kind": "branch", "ref": "local-only"})
    assert git(path, "rev-parse", "HEAD") == tip
    other = made(paired, branch="feat/d", base={"kind": "commit", "ref": first[:10]})
    assert git(other, "rev-parse", "HEAD") == first


def test_a_commit_or_a_branch_that_is_not_there_is_refused_in_words(paired, origin):
    with pytest.raises(RuntimeError, match="commit is not known"):
        made(paired, branch="feat/e", base={"kind": "commit", "ref": "deadbeef"})
    with pytest.raises(RuntimeError, match="not a branch"):
        made(paired, branch="feat/f", base={"kind": "branch", "ref": "nope"})


def test_a_branch_from_the_remote_keeps_its_committed_settings_and_hooks(paired, origin):
    settings = Path(origin, ".claude", "settings.json")
    settings.parent.mkdir()
    settings.write_text(
        '{"permissions": {"allow": ["Bash(make test:*)"], "deny": ["Read(./.env)"]},'
        ' "hooks": {"PostToolUse": [{"matcher": "Edit",'
        ' "hooks": [{"type": "command", "command": "make fmt"}]}]}}'
    )
    git(origin, "add", ".claude/settings.json")
    git(origin, *GIT_ID, "commit", "-q", "-m", "settings")
    git(origin, "push", "-q", "origin", "elsewhere:release/1.2")
    path = made(paired, branch="feat/r", base={"kind": "branch", "ref": "origin/release/1.2"})
    config = {"repos": {"widgets": str(origin)}}
    rights = sr.rights_of(str(path), config, "default", {})
    allow = {"kind": "allow", "rule": "Bash(make test:*)", "source": "project"}
    deny = {"kind": "deny", "rule": "Read(./.env)", "source": "project"}
    assert allow in rights["permissions"] and deny in rights["permissions"]
    assert [(h["event"], h["command"], h["source"]) for h in rights["hooks"]] == [
        ("PostToolUse", "make fmt", "project")
    ]
    assert rights["files"][0]["found"] is True


def test_a_branch_that_exists_is_used_as_it_is(paired, origin):
    first = made(paired, branch="feat/g", base={"kind": "default"})
    again = made(paired, branch="feat/g", base={"kind": "branch", "ref": "release/1.2"})
    assert again == first


PR9 = {"number": 9, "host": "github", "fork": False}
HEAD9 = "pr/9/fix/export-speed"


@pytest.fixture
def pull_request(origin):
    git(origin, "checkout", "-q", "-b", "contrib")
    tip = commit(origin, "pr.txt")
    git(origin, "push", "-q", "origin", "contrib:refs/pull/9/head")
    git(origin, "checkout", "-q", "elsewhere")
    return tip


def test_a_pull_request_is_checked_out_under_its_own_branch(paired, origin, pull_request):
    path = made(paired, branch=HEAD9, pr=PR9)
    assert git(path, "rev-parse", "HEAD") == pull_request
    assert git(path, "rev-parse", "--abbrev-ref", "HEAD") == HEAD9
    assert (path / "pr.txt").is_file()


def test_a_pull_request_never_takes_the_place_of_a_branch_of_the_repository(
    paired, origin, pull_request
):
    git(origin, "branch", "fix/export-speed", "origin/main")
    git(origin, "push", "-q", "origin", "fix/export-speed")
    before = git(origin, "rev-parse", "origin/fix/export-speed")
    path = made(paired, branch=HEAD9, pr=PR9)
    assert git(path, "rev-parse", "HEAD") == pull_request
    assert git(origin, "rev-parse", "refs/heads/fix/export-speed") == before
    assert git(origin, "rev-parse", "origin/fix/export-speed") == before
    with pytest.raises(RuntimeError, match=r"under pr/<number>/"):
        made(paired, branch="fix/export-speed", pr={**PR9, "number": 10})


def test_a_pull_request_that_cannot_be_fetched_is_refused_in_words(paired, origin):
    with pytest.raises(RuntimeError, match="could not fetch"):
        made(paired, branch="pr/77/fix/gone", pr={"number": 77, "host": "github"})


@pytest.fixture
def prepared(monkeypatch):
    found = []
    monkeypatch.setattr(sr, "prepare_worktree", lambda *a, **k: found.append(a[-1]))
    return found


def test_a_head_that_may_be_a_fork_gets_no_setup_copies_or_links(
    paired, origin, pull_request, prepared
):
    added = []
    for pr in ({"number": 9, "host": "github"}, {**PR9, "fork": True}):
        sr.folder_for(
            runner(paired),
            command(branch=f"pr/9/x{len(added)}", pr=pr),
            lambda *what: added.append(what),
        )
    assert prepared == [] and added == []


def test_a_head_of_the_repository_itself_keeps_the_setup(paired, origin, pull_request, prepared):
    added = []
    sr.folder_for(runner(paired), command(branch=HEAD9, pr=PR9), lambda *what: added.append(what))
    assert len(prepared) == 1 and len(added) == 1


def test_a_fork_is_never_run_in_auto_mode_and_says_so(paired):
    assert sr._sane(command(branch=HEAD9, pr=PR9, permission_mode="auto"))
    assert sr._sane(command(branch=HEAD9, pr={**PR9, "fork": True}, permission_mode="default"))
    assert not sr._sane(command(branch=HEAD9, pr={**PR9, "fork": True}, permission_mode="auto"))
    assert not sr._sane(
        command(branch=HEAD9, pr={"number": 9, "host": "github"}, permission_mode="auto")
    )
    assert not sr._sane(command(branch="fix/export-speed", pr=PR9))
    told = []
    found = runner(paired)
    found.hub.call = lambda method, path, body=None, seconds=40.0: told.append(body) or {}
    delivery = sr.Delivery(command(branch=HEAD9, pr={**PR9, "fork": True}), "run-1")
    sr.tell_fork(found, delivery)
    sr.tell_fork(found, sr.Delivery(command(branch=HEAD9, pr=PR9), "run-2"))
    assert len(told) == 1
    assert told[0]["event"] == "activity"
    assert told[0]["items"][0]["text"] == sr.FORK_NOTICE
    assert "not auto mode" in sr.FORK_NOTICE


@pytest.mark.parametrize(
    "change",
    [
        {"base": {"kind": "branch", "ref": "--upload-pack=x"}},
        {"base": {"kind": "branch", "ref": "../x"}},
        {"base": {"kind": "commit", "ref": "main"}},
        {"base": {"kind": "default", "ref": "main"}},
        {"base": {"kind": "default", "extra": 1}},
        {"base": "main"},
        {"pr": {"number": 0, "host": "github"}},
        {"pr": {"number": 5, "host": "ado"}},
        {"pr": {"number": "5", "host": "github"}},
        {"pr": {"number": 5, "host": "github", "ref": "x"}},
        {"branch": None, "base": {"kind": "default"}},
        {"branch": None, "pr": {"number": 5, "host": "github"}},
    ],
)
def test_a_command_with_an_odd_base_or_pull_request_is_never_run(change):
    good = {"branch": "feat/x", "base": {"kind": "default"}}
    assert sr._sane(command(**good))
    assert not sr._sane(command(**{**good, **change}))


def test_claude_in_a_fork_ignores_the_projects_own_config(tmp_path):
    fork = sr.claude_args("claude", command(), tmp_path / "s.json", untrusted=True)
    assert ["--setting-sources", "user"] == fork[fork.index("--setting-sources") :][:2]
    assert "--strict-mcp-config" in fork
    assert fork[fork.index("--mcp-config") + 1] == '{"mcpServers":{}}'
    assert str(tmp_path / "s.json") == fork[fork.index("--settings") + 1]
    plain = sr.claude_args("claude", command(), tmp_path / "s.json")
    assert not {"--setting-sources", "--strict-mcp-config", "--mcp-config"} & set(plain)
    with pytest.raises(RuntimeError, match="never runs in auto mode"):
        sr.claude_args(
            "claude", command(permission_mode="auto"), tmp_path / "s.json", untrusted=True
        )


def test_codex_refuses_a_head_that_may_be_a_fork(paired, origin, pull_request):
    assert sr.AGENTS["codex"].refusal(command(branch=HEAD9, pr={**PR9, "fork": True}))
    assert sr.AGENTS["codex"].refusal(command(branch=HEAD9, pr=PR9)) is None
    path = made(paired, branch=HEAD9, pr={**PR9, "fork": True})
    assert sr.untrusted_run(paired, command(kind="send"), str(path))


def test_the_fork_status_stays_with_the_worktree_for_later_messages(
    paired, origin, pull_request, prepared
):
    path = made(paired, branch=HEAD9, pr={"number": 9, "host": "github"})
    entry = sr.made_worktrees(paired)[sr.worktree_id(str(path))]
    assert entry["fork"] is True
    # A later send names no pull request and no branch: the worktree still says fork.
    assert sr.untrusted_run(paired, command(kind="send"), str(path))
    # A start on the same branch without its pull request is still the untrusted flow.
    assert sr.untrusted_run(paired, command(branch=HEAD9), None)
    again = made(paired, branch=HEAD9)
    assert again == path and prepared == []
    # An ordinary worktree is not.
    plain = made(paired, branch="feat/plain", base={"kind": "default"})
    assert not sr.untrusted_run(paired, command(kind="send"), str(plain))
    assert len(prepared) == 1


def test_a_pr_branch_made_without_its_pull_request_gets_no_setup(paired, origin, prepared):
    path = made(paired, branch="pr/4/odd", base={"kind": "default"})
    assert prepared == []
    assert sr.made_worktrees(paired)[sr.worktree_id(str(path))]["fork"] is True


def test_the_runner_says_it_starts_from_a_source():
    assert "start_source" in sr.SUPPORTS
    assert sr.ClaudeCode.supports["start_source"] is True
    assert sr.Codex.supports["start_source"] is True
