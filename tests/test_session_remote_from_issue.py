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


def test_a_branch_that_exists_is_used_as_it_is(paired, origin):
    first = made(paired, branch="feat/g", base={"kind": "default"})
    again = made(paired, branch="feat/g", base={"kind": "branch", "ref": "release/1.2"})
    assert again == first


def test_a_pull_request_is_checked_out_on_its_head_branch(paired, origin, tmp_path):
    git(origin, "checkout", "-q", "-b", "contrib")
    tip = commit(origin, "pr.txt")
    git(origin, "push", "-q", "origin", "contrib:refs/pull/9/head")
    git(origin, "checkout", "-q", "elsewhere")
    path = made(paired, branch="fix/export-speed", pr={"number": 9, "host": "github"})
    assert git(path, "rev-parse", "HEAD") == tip
    assert git(path, "rev-parse", "--abbrev-ref", "HEAD") == "fix/export-speed"
    assert (path / "pr.txt").is_file()


def test_a_pull_request_that_cannot_be_fetched_is_refused_in_words(paired, origin):
    with pytest.raises(RuntimeError, match="could not fetch"):
        made(paired, branch="fix/gone", pr={"number": 77, "host": "github"})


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


def test_the_runner_says_it_starts_from_a_source():
    assert "start_source" in sr.SUPPORTS
    assert sr.ClaudeCode.supports["start_source"] is True
    assert sr.Codex.supports["start_source"] is True
