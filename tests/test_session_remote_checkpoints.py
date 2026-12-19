"""A worktree kept before each message (clients/session_upload/session_remote.py, issue #572):
hidden refs, never the index, HEAD or the branch; put back on a rewind; pruned."""

from __future__ import annotations

import time
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import GIT_ID, command, runner, sr, with_origin

paired, hub, files, repo, fake_claude = (
    base.paired,
    base.hub,
    base.files,
    base.repo,
    base.fake_claude,
)
SID = "3f2a9c1e-0000-4000-8000-000000000001"
MSG = "3f2a9c1e-0000-4000-8000-0000000000aa"


def git(folder: Path | str, *args: str) -> str:
    done = sr._git(str(folder), *args)
    assert done.returncode == 0, done.stderr
    return done.stdout


@pytest.fixture
def work(repo, tmp_path):
    with_origin(repo, tmp_path)
    Path(repo, ".gitignore").write_text("secret.env\n")
    Path(repo, "a.txt").write_text("one\n")
    Path(repo, "gone.txt").write_text("keep me\n")
    git(repo, "add", ".")
    git(repo, *GIT_ID, "commit", "-q", "-m", "base")
    Path(repo, "a.txt").write_text("two\n")  # tracked, modified
    Path(repo, "new.txt").write_text("fresh\n")  # untracked
    Path(repo, "secret.env").write_text("TOKEN=1\n")  # ignored
    git(repo, "add", "a.txt")  # a staged change, to be left as it is
    Path(repo, "a.txt").write_text("three\n")
    return repo


def state(repo):
    return (
        git(repo, "status", "--porcelain=v1", "--ignored"),
        git(repo, "rev-parse", "HEAD"),
        git(repo, "symbolic-ref", "HEAD"),
        git(repo, "diff", "--cached"),
    )


def test_a_snapshot_holds_every_file_but_the_ignored_and_touches_nothing(work):
    before = state(work)
    ref = sr.take_checkpoint(str(work), SID, MSG)
    assert ref == f"refs/lineup/checkpoints/{SID}/1"
    assert state(work) == before, "index, HEAD, branch and files as they were"
    held = git(work, "ls-tree", "-r", "--name-only", ref).split()
    assert held == [".gitignore", "a.txt", "gone.txt", "new.txt"]
    assert git(work, "show", f"{ref}:a.txt") == "three\n"
    assert MSG in git(work, "log", "-1", "--format=%s", ref)
    assert sr.take_checkpoint(str(work), SID, MSG) == f"refs/lineup/checkpoints/{SID}/2"
    assert "checkpoints" not in git(work, "branch", "--all")


def test_a_folder_that_is_not_a_repository_is_skipped(tmp_path):
    folder = tmp_path / "plain"
    folder.mkdir()
    assert sr.take_checkpoint(str(folder), SID, MSG) is None
    assert sr.take_checkpoint(str(folder), "../x", MSG) is None


def test_a_repository_with_no_commit_is_kept_too(tmp_path):
    folder = tmp_path / "fresh"
    folder.mkdir()
    git(folder, "init", "-q", "-b", "main")
    (folder / "x.txt").write_text("x\n")
    ref = sr.take_checkpoint(str(folder), SID, MSG)
    assert git(folder, "ls-tree", "--name-only", ref).split() == ["x.txt"]


def test_a_restore_puts_the_files_back_and_nothing_else(work):
    ref = sr.take_checkpoint(str(work), SID, MSG)
    Path(work, "a.txt").write_text("changed by the agent\n")
    Path(work, "gone.txt").unlink()
    Path(work, "new.txt").unlink()
    Path(work, "dir").mkdir()
    Path(work, "dir", "made.txt").write_text("made\n")
    Path(work, "secret.env").write_text("TOKEN=2\n")
    index = git(work, "diff", "--cached")
    head = git(work, "rev-parse", "HEAD")
    preview = sr.checkpoint_preview(str(work), ref)
    assert sorted((c["path"], c["action"]) for c in preview) == [
        ("a.txt", "restore"),
        ("dir/made.txt", "delete"),
        ("gone.txt", "restore"),
        ("new.txt", "restore"),
    ]
    assert Path(work, "dir", "made.txt").exists(), "a preview changes nothing"
    assert sr.checkpoint_restore(str(work), ref) == preview
    assert Path(work, "a.txt").read_text() == "three\n"
    assert Path(work, "gone.txt").read_text() == "keep me\n"
    assert Path(work, "new.txt").read_text() == "fresh\n"
    assert not Path(work, "dir").exists()
    assert Path(work, "secret.env").read_text() == "TOKEN=2\n", "ignored files are left alone"
    assert git(work, "diff", "--cached") == index and git(work, "rev-parse", "HEAD") == head
    assert sr.checkpoint_restore(str(work), ref) == [], "nothing left to change"


def test_a_ref_outside_the_checkpoints_is_refused(work):
    assert sr.checkpoint_restore(str(work), "refs/heads/main") is None
    assert sr.checkpoint_preview(str(work), f"refs/lineup/checkpoints/{SID}/9") is None


def test_the_old_ones_go_and_so_do_those_of_a_removed_worktree(work):
    ref = sr.take_checkpoint(str(work), SID, MSG)
    sr.take_checkpoint(str(work), SID, MSG)
    assert sr.prune_checkpoints(str(work), now=time.time()) == 0
    assert git(work, "for-each-ref", "refs/lineup").count("\n") == 2
    assert sr.prune_checkpoints(str(work), worktree="/elsewhere") == 0
    assert sr.prune_checkpoints(str(work), worktree=str(work)) == 2
    assert git(work, "for-each-ref", "refs/lineup") == ""
    assert ref.endswith("/1")


def test_fourteen_days_old_ones_are_pruned(work):
    sr.take_checkpoint(str(work), SID, MSG)
    later = time.time() + 15 * 86400
    assert sr.prune_checkpoints(str(work), now=later) == 1
    assert git(work, "for-each-ref", "refs/lineup") == ""


def test_removing_a_worktree_drops_its_checkpoints(paired, repo, tmp_path):
    with_origin(repo, tmp_path)
    found = runner(paired)
    path = sr.folder_for(found, command(branch="feat/y"))
    assert sr.take_checkpoint(path, SID, MSG)
    other = sr.take_checkpoint(str(repo), SID, MSG)
    assert other and git(repo, "for-each-ref", "refs/lineup").count("\n") == 2
    entry = {"folder": str(repo), "repo": "widgets", "branch": "feat/y", "made_branch": True}
    assert sr.remove_worktree(found, entry, path) is True
    assert git(repo, "for-each-ref", "refs/lineup").count("\n") == 1


def test_a_message_from_the_app_is_kept_before_it_runs(paired, hub, repo, tmp_path, fake_claude):
    script, _ = fake_claude
    with_origin(repo, tmp_path)
    Path(repo, "work.txt").write_text("before\n")
    hub.offer(command(branch="feat/x"))
    found = runner(paired, script)
    found.step(0)
    for live in list(found.lives.values()):
        live.thread.join(30)
    assert len(git(repo, "for-each-ref", "refs/lineup").splitlines()) == 1


def test_the_switch_turns_it_off(paired, hub, repo, tmp_path, fake_claude):
    script, _ = fake_claude
    with_origin(repo, tmp_path)
    cfg = sr.load_config(paired)
    cfg["checkpoints"] = {"enabled": False}
    sr.save_config(paired, cfg)
    hub.offer(command(branch="feat/x"))
    found = runner(paired, script)
    found.step(0)
    for live in list(found.lives.values()):
        live.thread.join(30)
    assert git(repo, "for-each-ref", "refs/lineup") == ""
