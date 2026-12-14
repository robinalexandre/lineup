"""A session's changes on the runner (clients/session_upload/session_remote.py, docs/hub-api.md
§8.11): committed and uncommitted since the base, ignored files never, images side by side,
read only in a folder offered to the app, and sent when the hub asks or a message ends."""

from __future__ import annotations

import base64
import json
import time
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import GIT_ID, SECRET, command, runner, sr, with_origin

paired, hub, files, repo, fake_claude = (
    base.paired,
    base.hub,
    base.files,
    base.repo,
    base.fake_claude,
)
SID = "3f2a9c1e-0000-4000-8000-000000000001"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 16


def git(folder: Path | str, *args: str) -> None:
    base._git(Path(folder), *args)


@pytest.fixture
def worked(paired, repo, tmp_path):
    """A clone of origin/main with one commit of work and edits not committed."""
    with_origin(repo, tmp_path)
    Path(repo, ".gitignore").write_text(".env\n")
    Path(repo, "app.py").write_text("print('a')\nprint('b')\n")
    Path(repo, "logo.png").write_bytes(PNG)
    git(repo, "add", ".")
    git(repo, *GIT_ID, "commit", "-q", "-m", "app")
    git(repo, "push", "-q", "origin", "main")
    git(repo, "checkout", "-q", "-b", "feat/x")
    Path(repo, "committed.txt").write_text("one\n")
    git(repo, "add", "committed.txt")
    git(repo, *GIT_ID, "commit", "-q", "-m", "work")
    Path(repo, "app.py").write_text("print('a')\nprint('c')\n")
    Path(repo, "logo.png").write_bytes(PNG + b"\1")
    Path(repo, "notes.md").write_text(f"token {SECRET}\n")
    Path(repo, ".env").write_text(f"KEY={SECRET}\n")
    return paired, repo


def test_committed_and_uncommitted_since_the_merge_base(worked):
    paired, repo = worked
    found = sr.session_changes(paired, sr.load_config(paired), str(repo / "sub"))
    assert found == "not_allowed", "a folder that does not exist"
    found = sr.session_changes(paired, sr.load_config(paired), str(repo))
    assert found["base_ref"] == "origin/HEAD" or found["base_ref"] == "origin/main"
    assert found["branch"] == "feat/x" and sr.HEX_COMMIT.fullmatch(found["head"])
    committed = {f["path"]: f for f in found["committed"]["files"]}
    uncommitted = {f["path"]: f for f in found["uncommitted"]["files"]}
    assert set(committed) == {"committed.txt"}
    assert set(uncommitted) == {"app.py", "logo.png", "notes.md"}
    assert (uncommitted["app.py"]["additions"], uncommitted["app.py"]["deletions"]) == (1, 1)
    assert SECRET not in json.dumps(found), "redacted, and the ignored .env never read"
    image = uncommitted["logo.png"]["image"]
    assert image["type"] == "image/png"
    assert base64.b64decode(image["before"]) == PNG
    assert base64.b64decode(image["after"]) == PNG + b"\1"


def test_a_worktree_the_runner_made_counts_from_its_start(paired, repo, tmp_path):
    with_origin(repo, tmp_path)
    found = runner(paired)
    path = sr.folder_for(found, command(branch="feat/y"))
    Path(path, "new.txt").write_text("x\n")
    changes = sr.session_changes(paired, sr.load_config(paired), path)
    assert changes["base_ref"] == "start"
    assert [f["path"] for f in changes["uncommitted"]["files"]] == ["new.txt"]


def test_a_folder_not_offered_is_never_read(paired, tmp_path):
    other = tmp_path / "elsewhere"
    other.mkdir()
    git(other, "init", "-q")
    assert sr.session_changes(paired, sr.load_config(paired), str(other)) == "not_allowed"


def test_the_caps_are_shared_by_both_lists(worked, monkeypatch):
    paired, repo = worked
    monkeypatch.setattr(sr, "DIFF_FILES", 2)
    found = sr.session_changes(paired, sr.load_config(paired), str(repo))
    listed = found["committed"]["files"] + found["uncommitted"]["files"]
    assert len(listed) == 2 and found["uncommitted"]["truncated"] is True


def test_the_folder_now_is_the_last_one_in_the_transcript(paired, tmp_path):
    folder = paired.paths.projects / "-x"
    folder.mkdir()
    lines = [{"cwd": "/a"}, {"type": "x"}, {"cwd": "/a/.claude/worktrees/b"}]
    (folder / f"{SID}.jsonl").write_text("\n".join(json.dumps(x) for x in lines) + "\n")
    assert sr.latest_cwd(paired.paths, SID) == "/a/.claude/worktrees/b"


def test_a_request_from_the_hub_is_answered(worked, monkeypatch):
    paired, repo = worked
    found = runner(paired)
    folder = paired.paths.projects / "-x"
    folder.mkdir()
    (folder / f"{SID}.jsonl").write_text(json.dumps({"cwd": str(repo)}) + "\n")
    sent = []
    monkeypatch.setattr(found.hub, "call", lambda *args, **kwargs: sent.append(args))
    found.changes_requested(
        [{"id": "ch_0123456789abcdef", "session_id": SID}, {"id": "rm -rf", "session_id": SID}]
    )
    for _ in range(100):
        if sent:
            break
        time.sleep(0.05)
    ((method, path, body),) = sent
    assert (method, path) == ("POST", "/sessions/remote/runner/changes")
    assert body["request"] == "ch_0123456789abcdef" and body["changes"]["branch"] == "feat/x"
    assert found.changes_on is True


def test_an_unknown_session_says_so():
    body = sr.changes_body(None, {"repos": {}}, SID, None, "ch_0123456789abcdef")
    assert body == {"session_id": SID, "request": "ch_0123456789abcdef", "error": "not_found"}


@pytest.mark.parametrize("listed", [None, []])
def test_changes_go_after_each_message_to_a_hub_that_takes_them(
    paired, hub, repo, tmp_path, fake_claude, monkeypatch, listed
):
    script, _ = fake_claude
    with_origin(repo, tmp_path)
    sent = []
    monkeypatch.setattr(sr, "send_changes", lambda *args: sent.append(args[1:]))
    hub.changes = listed
    hub.offer(command(branch="feat/x"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == "done"
    assert [s[2] for s in sent] == ([] if listed is None else [None])
