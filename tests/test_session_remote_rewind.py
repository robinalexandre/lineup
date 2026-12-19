"""Rewinding a session to a message and forking it, on the runner
(clients/session_upload/session_remote.py, docs/hub-api.md §8.25, runner 1.23): the point Claude
Code resumes at is read from the transcript, the files come back only after a list the user saw
and only if it still holds, a fresh checkpoint is kept first, and git's index, HEAD, the branch and
ignored files are never touched. Run against real temporary git repositories."""

from __future__ import annotations

import json
import threading
from pathlib import Path
from types import SimpleNamespace

import pytest
import test_session_remote as base
from test_session_remote import GIT_ID, NEW, SESSION, command, runner, sr, with_origin

paired, hub, files, repo, fake_claude = (
    base.paired,
    base.hub,
    base.files,
    base.repo,
    base.fake_claude,
)

U1 = "aaaaaaaa-0000-4000-8000-000000000001"
A1 = "aaaaaaaa-0000-4000-8000-000000000002"
U2 = "aaaaaaaa-0000-4000-8000-000000000003"
T2 = "aaaaaaaa-0000-4000-8000-000000000004"
A2 = "aaaaaaaa-0000-4000-8000-000000000005"
S2 = "aaaaaaaa-0000-4000-8000-000000000006"
U3 = "aaaaaaaa-0000-4000-8000-000000000007"
A3 = "aaaaaaaa-0000-4000-8000-000000000008"
NEXT = "aaaaaaaa-0000-4000-8000-000000000009"


def git(folder: Path | str, *args: str) -> str:
    done = sr._git(str(folder), *args)
    assert done.returncode == 0, done.stderr
    return done.stdout


def entry(kind, uuid, parent, content, folder, **extra):
    return {
        "type": kind,
        "uuid": uuid,
        "parentUuid": parent,
        "cwd": str(folder),
        "message": {"role": kind, "content": content},
        **extra,
    }


def write_transcript(paired, folder, session=SESSION, rows=None, project="-dev-widgets"):
    rows = rows or [
        entry("user", U1, None, "first", folder),
        entry("assistant", A1, U1, [{"type": "text", "text": "one"}], folder),
        entry("user", U2, A1, "second", folder),
        entry("assistant", T2, U2, [{"type": "tool_use", "id": "t", "name": "Bash"}], folder),
        entry("user", S2, T2, [{"type": "tool_result", "tool_use_id": "t"}], folder),
        entry("assistant", A2, S2, [{"type": "text", "text": "two"}], folder),
        entry("user", U3, A2, "third", folder),
        entry("assistant", A3, U3, [{"type": "text", "text": "three"}], folder),
    ]
    transcript = paired.paths.projects / project / f"{session}.jsonl"
    transcript.parent.mkdir(parents=True, exist_ok=True)
    transcript.write_text("".join(json.dumps(r) + "\n" for r in rows))
    return transcript


@pytest.fixture
def work(paired, repo, tmp_path):
    """A repository with a tracked, an untracked and an ignored file, and a session in it."""
    with_origin(repo, tmp_path)
    Path(repo, ".gitignore").write_text("secret.env\n")
    Path(repo, "a.txt").write_text("one\n")
    git(repo, "add", ".")
    git(repo, *GIT_ID, "commit", "-q", "-m", "base")
    Path(repo, "new.txt").write_text("fresh\n")
    Path(repo, "secret.env").write_text("TOKEN=1\n")
    write_transcript(paired, repo)
    return repo


def switched(paired, *args):
    assert sr.main(["rewind", *args], paired) == 0
    return runner(paired)


def git_state(repo):
    return (
        git(repo, "rev-parse", "HEAD"),
        git(repo, "symbolic-ref", "HEAD"),
        git(repo, "diff", "--cached"),
        Path(repo, "secret.env").read_text(),
    )


def ask(found, op, **extra):
    request = {"id": "rw_" + "a" * 16, "session_id": SESSION, "op": op, **extra}
    return sr.rewind_answer(found, request)


def session_moves_on(repo):
    """What the agent did after the checkpoint of U2: files changed, made and removed."""
    Path(repo, "a.txt").write_text("changed by the agent\n")
    Path(repo, "new.txt").unlink()
    Path(repo, "made.txt").write_text("made\n")
    Path(repo, "secret.env").write_text("TOKEN=2\n")


# --- Where Claude Code resumes ---------------------------------------------------------------


def test_a_prompt_resumes_at_the_assistant_message_it_follows(paired, repo):
    write_transcript(paired, repo)
    assert sr.rewind_point(paired.paths, SESSION, U2) == {"resume_at": A1}
    # Past a turn of tool calls: the last assistant message of the turn before, not a tool's.
    assert sr.rewind_point(paired.paths, SESSION, U3) == {"resume_at": A2}


def test_the_first_prompt_has_nothing_before_it(paired, repo):
    write_transcript(paired, repo)
    assert sr.rewind_point(paired.paths, SESSION, U1) == "first_message"


def test_only_a_prompt_a_person_typed_can_be_rewound_to(paired, repo):
    write_transcript(paired, repo)
    assert sr.rewind_point(paired.paths, SESSION, S2) == "not_prompt"
    assert sr.rewind_point(paired.paths, SESSION, A1) == "not_found"
    assert sr.rewind_point(paired.paths, SESSION, "bbbbbbbb-0000-4000-8000-000000000001") == (
        "not_found"
    )
    assert sr.rewind_point(paired.paths, "../x", U2) == "invalid"
    assert sr.rewind_point(paired.paths, NEW, U2) == "not_found"


def test_a_message_on_a_branch_after_an_earlier_rewind_follows_its_own_chain(paired, repo):
    rows = [
        entry("user", U1, None, "first", repo),
        entry("assistant", A1, U1, [{"type": "text", "text": "one"}], repo),
        entry("user", U2, A1, "second", repo),
        entry("assistant", A2, U2, [{"type": "text", "text": "dead branch"}], repo),
        entry("user", U3, A1, "second again", repo),
        entry("assistant", A3, U3, [{"type": "text", "text": "live branch"}], repo),
        entry("user", NEXT, A3, "next", repo),
    ]
    write_transcript(paired, repo, rows=rows)
    assert sr.rewind_point(paired.paths, SESSION, NEXT) == {"resume_at": A3}
    assert sr.rewind_point(paired.paths, SESSION, U3) == {"resume_at": A1}


def test_a_transcript_of_a_broken_chain_is_not_followed_forever(paired, repo):
    rows = [entry("user", U1, U2, "loop", repo), entry("user", U2, U1, "loop", repo)]
    write_transcript(paired, repo, rows=rows)
    assert sr.rewind_point(paired.paths, SESSION, U1) == "first_message"


# --- The command line ------------------------------------------------------------------------


def test_the_resume_point_and_the_fork_are_fixed_flags(tmp_path):
    settings = tmp_path / "s.json"
    rewound = sr.claude_args("claude", command("send"), settings, True, resume_at=A1)
    assert rewound[rewound.index("--resume-session-at") + 1] == A1
    assert "--fork-session" not in rewound and rewound[rewound.index("--resume") + 1] == SESSION
    plain = sr.claude_args("claude", command("send"), settings, True)
    assert "--resume-session-at" not in plain
    forked = sr.claude_args("claude", command(), settings, True, fork=(SESSION, A1))
    assert forked[forked.index("--resume") + 1] == SESSION
    assert forked[forked.index("--session-id") + 1] == NEW
    assert "--fork-session" in forked and forked[forked.index("--resume-session-at") + 1] == A1
    for bad in ("--x", "../x", ""):
        with pytest.raises(RuntimeError):
            sr.claude_args("claude", command("send"), settings, True, resume_at=bad)
        with pytest.raises(RuntimeError):
            sr.claude_args("claude", command(), settings, True, fork=(bad, A1))


def test_a_fork_is_a_start_for_claude_with_two_plain_ids():
    fork = {"session_id": SESSION, "message_uuid": U2}
    assert sr._sane(command(fork=fork))
    assert not sr._sane(command("send", fork=fork))
    assert not sr._sane(command(agent="codex", fork=fork))
    for bad in (
        {"session_id": "../x", "message_uuid": U2},
        {"session_id": SESSION, "message_uuid": "--x"},
        {"session_id": SESSION},
        {**fork, "extra": 1},
        "x",
    ):
        assert not sr._sane(command(fork=bad))


# --- Putting the files back ------------------------------------------------------------------


def test_a_preview_lists_what_would_change_and_changes_nothing(paired, work):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    before = git_state(work)
    data = ask(found, "preview", message_uuid=U2)["data"]
    assert data["busy"] is None and data["files"] == "ok" and data["checkpoint"]["n"] == 1
    assert sorted((c["path"], c["action"]) for c in data["changes"]) == [
        ("a.txt", "restore"),
        ("made.txt", "delete"),
        ("new.txt", "restore"),
    ]
    assert data["total"] == 3 and len(data["digest"]) == 64
    assert git_state(work) == before and Path(work, "made.txt").exists()


def test_a_preview_says_why_there_is_no_list(paired, work):
    found = switched(paired, "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    assert ask(found, "preview", message_uuid=U2)["data"]["files"] == "off"
    found = switched(paired, "--files", "allow")
    assert ask(found, "preview", message_uuid=U3)["data"] == {
        "busy": None,
        "files": "none",
        "checkpoint": None,
    }


def test_a_rewind_without_files_touches_no_file_and_notes_the_point(paired, work):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    before = git_state(work)
    answer = ask(found, "rewind", message_uuid=U2)
    assert answer == {"result": "done", "data": {"restored": 0, "undo": None}}
    assert Path(work, "a.txt").read_text() == "changed by the agent\n"
    assert git_state(work) == before
    assert sr.rewind_mark(paired, SESSION) == A1


def test_the_files_come_back_after_the_list_and_can_be_put_back_again(paired, work):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    listing = ask(found, "preview", message_uuid=U2)["data"]
    before = git_state(work)
    answer = ask(found, "rewind", message_uuid=U2, restore_files=True, digest=listing["digest"])
    assert answer["result"] == "done" and answer["data"]["restored"] == 3
    assert Path(work, "a.txt").read_text() == "one\n"
    assert Path(work, "new.txt").read_text() == "fresh\n"
    assert not Path(work, "made.txt").exists()
    assert git_state(work) == before, "HEAD, the branch, the index and ignored files untouched"
    assert sr.rewind_mark(paired, SESSION) == A1

    undo = answer["data"]["undo"]
    assert undo["total"] == 3 and len(undo["digest"]) == 64
    back = ask(found, "restore", checkpoint=undo["n"], digest=undo["digest"])
    assert back["result"] == "done"
    assert Path(work, "a.txt").read_text() == "changed by the agent\n"
    assert Path(work, "made.txt").read_text() == "made\n"
    assert not Path(work, "new.txt").exists()
    assert git_state(work) == before


def test_a_list_that_no_longer_matches_restores_nothing(paired, work):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    listing = ask(found, "preview", message_uuid=U2)["data"]
    Path(work, "late.txt").write_text("written after the list was shown\n")
    answer = ask(found, "rewind", message_uuid=U2, restore_files=True, digest=listing["digest"])
    assert answer == {"result": "refused", "code": "changed"}
    assert Path(work, "a.txt").read_text() == "changed by the agent\n"
    assert Path(work, "late.txt").exists()
    assert sr.rewind_mark(paired, SESSION) is None, "a refused rewind leaves the conversation too"
    for digest in (None, "", "x" * 64, 5):
        again = ask(found, "rewind", message_uuid=U2, restore_files=True, digest=digest)
        assert again["code"] == "changed"


def test_putting_files_back_needs_the_second_switch_and_a_checkpoint(paired, work):
    found = switched(paired, "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    asked = {"message_uuid": U2, "restore_files": True, "digest": "0" * 64}
    assert ask(found, "rewind", **asked)["code"] == "files_off"
    assert ask(found, "restore", checkpoint=1, digest="0" * 64)["code"] == "files_off"
    found = switched(paired, "--files", "allow")
    assert ask(found, "rewind", **{**asked, "message_uuid": U3})["code"] == "no_checkpoint"
    assert sr.rewind_mark(paired, SESSION) is None


def test_the_folder_is_kept_before_it_is_restored(paired, work, monkeypatch):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    listing = ask(found, "preview", message_uuid=U2)["data"]
    monkeypatch.setattr(sr, "take_checkpoint", lambda *a, **k: None)
    answer = ask(found, "rewind", message_uuid=U2, restore_files=True, digest=listing["digest"])
    assert answer == {"result": "refused", "code": "undo_failed"}
    assert Path(work, "a.txt").read_text() == "changed by the agent\n"
    assert sr.rewind_mark(paired, SESSION) is None


def test_the_first_checkpoint_of_a_message_tried_again_is_the_one_restored(paired, work):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    Path(work, "a.txt").write_text("half way\n")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    assert ask(found, "preview", message_uuid=U2)["data"]["checkpoint"]["n"] == 1


def test_a_checkpoint_of_another_folder_is_not_used(paired, work, tmp_path):
    found = switched(paired, "allow", "--files", "allow")
    other = tmp_path / "other"
    sr._git(str(work), "worktree", "add", "-q", "-b", "side", str(other))
    assert sr.take_checkpoint(str(other), SESSION, U2)
    assert ask(found, "preview", message_uuid=U2)["data"]["files"] == "none"


# --- Not while it works -----------------------------------------------------------------------


class BusyLive(sr.Live):
    def __init__(self, busy: bool, open_turn: bool = False) -> None:
        self.busy, self.turn_open = busy, open_turn
        self.cwd = None
        self.process = None
        self.closed = False
        self.thread = SimpleNamespace(is_alive=lambda: not self.closed, join=lambda s=None: None)

    def idle(self):
        return not self.busy

    def close(self):
        self.closed = True


@pytest.mark.parametrize("live", [BusyLive(True), BusyLive(False, True)])
def test_nothing_is_changed_while_the_session_works(paired, work, live):
    found = switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, U2)
    session_moves_on(work)
    found.lives[SESSION] = live
    listing = ask(found, "preview", message_uuid=U2)["data"]
    assert listing["busy"] == "running"
    for op, extra in (
        ("rewind", {"message_uuid": U2, "restore_files": True, "digest": listing["digest"]}),
        ("rewind", {"message_uuid": U2}),
        ("restore", {"checkpoint": 1, "digest": listing["digest"]}),
    ):
        assert ask(found, op, **extra) == {"result": "refused", "code": "running"}
    assert Path(work, "a.txt").read_text() == "changed by the agent\n"
    assert sr.rewind_mark(paired, SESSION) is None and not live.closed


def test_an_idle_process_is_ended_so_the_next_message_reads_the_rewind(paired, work):
    found = switched(paired, "allow")
    live = BusyLive(False)
    found.lives[SESSION] = live
    assert ask(found, "rewind", message_uuid=U2)["result"] == "done"
    assert live.closed and sr.rewind_mark(paired, SESSION) == A1


def test_a_session_open_in_a_terminal_is_not_rewound(paired, work, monkeypatch):
    found = switched(paired, "allow")
    monkeypatch.setattr(sr, "open_in_a_terminal", lambda *a: True)
    assert ask(found, "rewind", message_uuid=U2)["code"] == "open_elsewhere"


def test_the_switch_and_the_session_are_checked_first(paired, work):
    found = switched(paired, "deny")
    assert ask(found, "rewind", message_uuid=U2) == {"result": "refused", "code": "off"}
    found = switched(paired, "allow")
    assert ask(found, "rewind", message_uuid=U1)["code"] == "first_message"
    assert ask(found, "rewind", message_uuid="x")["code"] == "invalid"
    assert ask(found, "rewind", message_uuid=S2)["code"] == "not_prompt"
    other = {"id": "rw_" + "b" * 16, "session_id": NEW, "op": "rewind", "message_uuid": U2}
    assert sr.rewind_answer(found, other)["code"] == "not_found"


def test_a_fork_is_checked_and_nothing_else(paired, work):
    found = switched(paired, "allow")
    assert ask(found, "fork", message_uuid=U2) == {"result": "done", "data": {}}
    assert ask(found, "fork", message_uuid=U1)["code"] == "first_message"
    assert sr.rewind_mark(paired, SESSION) is None


def test_the_runner_answers_each_request_in_its_own_thread(paired, work, monkeypatch):
    found = switched(paired, "allow")
    done = threading.Event()
    sent = []

    def call(method, path, body=None, seconds=40.0):
        sent.append((method, path, body))
        done.set()

    monkeypatch.setattr(found.hub, "call", call)
    good = {"id": "rw_" + "a" * 16, "session_id": SESSION, "op": "fork", "message_uuid": U2}
    found.rewinds_requested(
        ["no", {**good, "id": "x"}, {**good, "op": "rm"}, {**good, "session_id": "../x"}, good]
    )
    assert done.wait(10)
    ((method, path, body),) = sent
    assert method == "POST" and path == "/sessions/remote/runner/rewind-requests/" + good["id"]
    assert body == {"result": "done", "data": {}}


def test_the_report_says_where_the_switches_stand(paired):
    assert runner(paired).report(0)["rewind"] == "on"
    assert runner(paired).report(0)["rewind_files"] == "off"
    found = switched(paired, "allow", "--files", "allow")
    assert found.report(0)["rewind_files"] == "on"
    assert switched(paired, "deny").report(0)["rewind"] == "off"
    assert "rewind" in sr.AGENTS["claude"].supports and not sr.AGENTS["codex"].supports["rewind"]


# --- The next process --------------------------------------------------------------------------


def test_the_next_message_resumes_at_the_point_until_claude_took_it(
    paired, hub, work, fake_claude, monkeypatch
):
    script, record = fake_claude
    monkeypatch.setenv("FAKE_CLAUDE_PROJECTS", str(paired.paths.projects))
    found = switched(paired, "allow")
    assert ask(found, "rewind", message_uuid=U2)["result"] == "done"
    hub.offer(command("send", message_uuid=NEXT, attempt=1))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    argv = json.loads(record.read_text())["argv"]
    assert argv[argv.index("--resume-session-at") + 1] == A1
    assert argv[argv.index("--resume") + 1] == SESSION
    assert sr.rewind_mark(paired, SESSION) is None, "Claude took the message: the note is done"


def test_the_note_stays_until_claude_takes_a_message(paired, hub, work, fake_claude):
    script, record = fake_claude
    found = switched(paired, "allow")
    ask(found, "rewind", message_uuid=U2)
    broken = paired.paths.home / "broken-claude"
    broken.write_text("#!/bin/sh\nexit 3\n")
    broken.chmod(0o755)
    hub.offer(command("send", message_uuid=NEXT, attempt=1))
    failing = runner(paired, broken)
    failing.step(0)
    failing.join(60)
    assert sr.rewind_mark(paired, SESSION) == A1


def test_a_fork_starts_a_new_session_from_the_source_in_the_same_folder(
    paired, hub, work, fake_claude
):
    script, record = fake_claude
    hub.offer(command(repo="widgets", fork={"session_id": SESSION, "message_uuid": U2}))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    argv = done["argv"]
    assert argv[argv.index("--resume") + 1] == SESSION and "--fork-session" in argv
    assert argv[argv.index("--session-id") + 1] == NEW
    assert argv[argv.index("--resume-session-at") + 1] == A1
    assert Path(done["cwd"]).resolve() == Path(work).resolve()
    assert hub.events[-1]["event"] == "done"
    assert list(paired.paths.projects.glob("*/*.jsonl")) == [
        paired.paths.projects / "-dev-widgets" / f"{SESSION}.jsonl"
    ]


def test_a_fork_in_a_new_worktree_gets_a_copy_of_the_source_beside_it_for_the_run(
    paired, hub, work, fake_claude
):
    script, record = fake_claude
    hub.offer(
        command(
            repo="widgets", branch="feat/fork", fork={"session_id": SESSION, "message_uuid": U2}
        )
    )
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert Path(done["cwd"]).name == "lineup-feat-fork"
    assert hub.events[-1]["event"] == "done"
    assert list(paired.paths.projects.glob("*/*.jsonl")) == [
        paired.paths.projects / "-dev-widgets" / f"{SESSION}.jsonl"
    ], "the copy made for the run is gone with it"


def test_a_fork_from_a_message_that_cannot_be_forked_fails_in_words(paired, hub, work, fake_claude):
    script, record = fake_claude
    hub.offer(command(repo="widgets", fork={"session_id": SESSION, "message_uuid": U1}))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists()
    last = hub.events[-1]
    assert last["event"] == "failed" and "Nothing came before" in last["detail"]


# --- A fork is checked by the runner itself -----------------------------------------------------

PRSRC = "5c1d0c2e-1111-4000-8000-0000000000c1"
FORKED = "5c1d0c2e-1111-4000-8000-0000000000c2"


def forking(session=SESSION, message=U2, **extra):
    return command(repo="widgets", fork={"session_id": session, "message_uuid": message}, **extra)


@pytest.fixture
def pr_work(paired, work):
    """A session working in the worktree of a ``pr/`` branch, and a fork of it in that folder."""
    path = sr.worktree_for(str(work), "pr/12/fix")
    write_transcript(paired, path, session=PRSRC, project="-pr")
    write_transcript(paired, path, session=FORKED, project="-pr")
    return path


def test_a_start_that_forks_is_refused_by_the_runner_when_this_computer_denies_it(
    paired, hub, work, fake_claude
):
    script, record = fake_claude
    switched(paired, "deny")
    hub.offer(forking(branch="feat/never"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists()
    assert "Rewinding is off" in hub.events[-1]["detail"]
    assert not Path(work, ".claude", "worktrees", "lineup-feat-never").exists()


def test_a_fork_of_a_session_outside_the_folders_this_computer_offers_never_runs(
    paired, hub, work, fake_claude, tmp_path
):
    script, record = fake_claude
    outside = tmp_path / "elsewhere"
    outside.mkdir()
    write_transcript(paired, outside, session=PRSRC, project="-outside")
    hub.offer(forking(session=PRSRC, branch="feat/never"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists() and "not one this computer offers" in hub.events[-1]["detail"]
    assert not Path(work, ".claude", "worktrees", "lineup-feat-never").exists()


def refused_fork(found, session, **extra):
    return sr.fork_refusal(found, forking(session=session, **extra))


def test_code_that_may_come_from_a_fork_is_never_forked_wherever_it_would_go(paired, work, pr_work):
    found = switched(paired, "allow")
    for extra in (
        {"branch": "pr/12/fix"},
        {"branch": "feat/new"},
        {},
        {"branch": "pr/12/fix", "permission_mode": "auto"},
        {"branch": "pr/12/fix", "base": {"kind": "default"}},
    ):
        assert refused_fork(found, PRSRC, **extra) == sr.FORK_UNTRUSTED_WORDS, extra
    assert "Start a new session instead" in sr.FORK_UNTRUSTED_WORDS
    # A fork of that fork would live in the same folder: just as refused.
    assert refused_fork(found, FORKED, branch="feat/new") == sr.FORK_UNTRUSTED_WORDS


def test_a_subfolder_of_a_worktree_made_from_a_fork_is_untrusted_too(paired, work):
    path = sr.worktree_for(str(work), "feat/looks-fine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/looks-fine", path, True, fork=True)
    sub = Path(path, "src", "deep")
    sub.mkdir(parents=True)
    write_transcript(paired, sub, session=PRSRC, project="-sub")
    found = switched(paired, "allow")
    assert refused_fork(found, PRSRC, branch="feat/other") == sr.FORK_UNTRUSTED_WORDS
    assert untrusted(paired, PRSRC, sub) is True


def untrusted(paired, session, folder):
    """The session's transcript says it works in ``folder``; whether the runner holds it so."""
    write_transcript(paired, folder, session=session, project="-probe")
    return sr.source_untrusted(paired, paired.paths, session)


def test_a_branch_switched_or_a_detached_head_inside_such_a_worktree_changes_nothing(paired, work):
    path = sr.worktree_for(str(work), "feat/looks-fine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/looks-fine", path, True, fork=True)
    git(path, "switch", "-q", "-c", "innocent-name")
    assert untrusted(paired, PRSRC, path) is True
    git(path, "checkout", "-q", "--detach")
    assert untrusted(paired, PRSRC, path) is True


def test_a_recorded_fork_worktree_with_a_broken_git_file_is_untrusted(paired, work):
    path = sr.worktree_for(str(work), "feat/looks-fine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/looks-fine", path, True, fork=True)
    Path(path, ".git").write_text("not a gitdir line\n")
    assert sr._git(path, "rev-parse", "--show-toplevel").returncode != 0
    assert untrusted(paired, PRSRC, path) is True
    # Even a worktree made here that is not from a fork stays closed when git cannot be read.
    mine = sr.worktree_for(str(work), "feat/mine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/mine", mine, True)
    Path(mine, ".git").write_text("not a gitdir line\n")
    assert untrusted(paired, FORKED, mine) is True


def test_a_session_that_started_in_a_fork_worktree_and_moved_out_is_untrusted(paired, work):
    path = sr.worktree_for(str(work), "feat/looks-fine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/looks-fine", path, True, fork=True)
    out = Path(work, "other")
    out.mkdir()
    rows = [
        entry("user", U1, None, "first", path),
        entry("assistant", A1, U1, [{"type": "text", "text": "one"}], out),
        entry("user", U2, A1, "second", out),
    ]
    write_transcript(paired, out, session=PRSRC, rows=rows, project="-moved")
    assert sr.session_cwd(paired.paths, PRSRC) == str(path)
    assert sr.latest_cwd(paired.paths, PRSRC) == str(out)
    assert sr.source_untrusted(paired, paired.paths, PRSRC) is True
    # The other way round: started in an ordinary folder, now in the fork worktree.
    rows = [entry("user", U1, None, "first", out), entry("user", U2, U1, "second", path)]
    write_transcript(paired, out, session=FORKED, rows=rows, project="-moved")
    assert sr.source_untrusted(paired, paired.paths, FORKED) is True


def test_a_folder_that_no_longer_exists_is_untrusted_at_the_start_too(
    paired, hub, work, fake_claude, tmp_path
):
    script, record = fake_claude
    gone = tmp_path / "gone-worktree"
    gone.mkdir()
    write_transcript(paired, gone, session=PRSRC, project="-gone")
    gone.rmdir()
    assert sr.source_untrusted(paired, paired.paths, PRSRC) is True
    hub.offer(forking(session=PRSRC, branch="feat/never"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists()
    assert not Path(work, ".claude", "worktrees", "lineup-feat-never").exists()


def test_a_detached_head_in_a_worktree_the_runner_made_is_untrusted(paired, work):
    path = sr.worktree_for(str(work), "feat/mine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/mine", path, True)
    assert untrusted(paired, PRSRC, path) is False
    git(path, "checkout", "-q", "--detach")
    assert untrusted(paired, PRSRC, path) is True
    git(work, "checkout", "-q", "--detach")
    assert untrusted(paired, PRSRC, str(work)) is False, "one's own checkout is fine"


def test_a_session_recorded_on_a_fork_worktree_stays_untrusted_when_its_folder_moved(
    paired, work, tmp_path
):
    path = sr.worktree_for(str(work), "feat/looks-fine")
    sr.remember_worktree(paired, "widgets", str(work), "feat/looks-fine", path, True, fork=True)
    sr.note_session(paired, path, PRSRC)
    elsewhere = Path(work, "other")
    elsewhere.mkdir()
    assert untrusted(paired, PRSRC, elsewhere) is True
    assert untrusted(paired, FORKED, elsewhere) is False


def test_a_git_folder_whose_branch_cannot_be_read_is_untrusted_and_a_plain_folder_is_not(
    paired, work, tmp_path, monkeypatch
):
    plain = tmp_path / "plain"
    plain.mkdir()
    assert untrusted(paired, PRSRC, plain) is False
    assert not sr.has_git_entry(str(plain))
    real = sr._git

    def failing(folder, *args):
        if args[:1] == ("symbolic-ref",):
            return sr.subprocess.CompletedProcess(args, 128, "", "fatal: broken")
        return real(folder, *args)

    monkeypatch.setattr(sr, "_git", failing)
    assert untrusted(paired, PRSRC, work) is True


def test_an_ordinary_session_is_still_forked_in_the_same_folder_and_in_a_new_worktree(paired, work):
    found = switched(paired, "allow")
    assert refused_fork(found, SESSION) is None
    assert refused_fork(found, SESSION, branch="feat/new") is None


def test_a_claude_code_without_the_flags_fails_in_words_and_keeps_the_rewind(paired, hub, work):
    found = switched(paired, "allow")
    ask(found, "rewind", message_uuid=U2)
    old = paired.paths.home / "old-claude"
    old.write_text("#!/bin/sh\necho \"error: unknown option '--resume-session-at'\" >&2\nexit 1\n")
    old.chmod(0o755)
    hub.offer(command("send", message_uuid=NEXT, attempt=1))
    failing = runner(paired, old)
    failing.step(0)
    failing.join(60)
    assert "too old to continue from an earlier message" in hub.events[-1]["detail"]
    assert sr.rewind_mark(paired, SESSION) == A1


def test_the_fork_check_also_runs_when_the_start_arrives_alone(
    paired, hub, work, pr_work, fake_claude
):
    script, record = fake_claude
    hub.offer(forking(session=PRSRC, branch="feat/new"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists() and "Start a new session instead" in hub.events[-1]["detail"]
    assert not Path(work, ".claude", "worktrees", "lineup-feat-new").exists()


def test_the_start_alone_is_refused_for_the_same_folder_too(
    paired, hub, work, pr_work, fake_claude
):
    script, record = fake_claude
    hub.offer(forking(session=PRSRC, branch="pr/12/fix"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists() and "Start a new session instead" in hub.events[-1]["detail"]


def test_the_fork_request_is_refused_for_code_from_a_fork_and_a_rewind_in_place_is_not(
    paired, work, pr_work
):
    found = switched(paired, "allow")
    request = {"id": "rw_" + "a" * 16, "op": "fork", "message_uuid": U2}
    for where in ("same", "worktree"):
        refused = sr.rewind_answer(found, {**request, "session_id": PRSRC, "where": where})
        assert refused == {"result": "refused", "code": "fork_untrusted"}
    assert sr.rewind_answer(found, {**request, "session_id": SESSION})["result"] == "done"
    rewind = {**request, "op": "rewind", "session_id": PRSRC}
    assert sr.rewind_answer(found, rewind)["result"] == "done"
