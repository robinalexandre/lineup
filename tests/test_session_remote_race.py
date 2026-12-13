"""A race's runs on the runner (clients/session_upload/session_remote.py, docs/sessions.md
"Racing agents"): the models a computer offers, the model flag on each agent's command line,
and the worktree's diff sent with the event that ends a race's command."""

from __future__ import annotations

import json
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


def git(folder: Path | str, *args: str) -> None:
    base._git(Path(folder), *args)


# --- Models ------------------------------------------------------------------------------


def test_claude_offers_its_aliases_and_codex_its_own_default(paired):
    found = runner(paired)
    agents = {a["id"]: a for a in found.report(0)["agents"]}
    assert agents["claude"]["models"] == ["opus", "sonnet", "haiku"]
    assert agents["codex"]["models"] == []


def test_the_models_are_set_on_the_computer_only(paired, capsys):
    assert sr.main(["models", "codex", "gpt-5-codex", "o4-mini"], paired) == 0
    assert "gpt-5-codex o4-mini" in capsys.readouterr().out
    assert sr.models_of(sr.load_config(paired), "codex") == ["gpt-5-codex", "o4-mini"]
    assert sr.main(["models", "codex", "--bad name"], paired) == 2
    assert sr.main(["models", "codex", "--default"], paired) == 0
    assert sr.models_of(sr.load_config(paired), "codex") == []
    # The hub never sets them: a poll's answer has no word on them.
    config = sr.load_config(paired)
    config["models"] = {"claude": ["sonnet", "rm -rf ~"]}
    assert sr.models_of(config, "claude") == ["sonnet"]


def test_the_model_goes_on_the_command_line_checked(tmp_path):
    settings = tmp_path / "s.json"
    args = sr.claude_args("claude", command(model="sonnet"), settings)
    assert args[args.index("--model") + 1] == "sonnet"
    assert "--model" not in sr.claude_args("claude", command(), settings)
    codex = sr.codex_args("codex", command(model="gpt-5-codex"), None)
    assert codex[codex.index("-m") + 1] == "gpt-5-codex"
    with pytest.raises(RuntimeError):
        sr.claude_args("claude", command(model="--dangerously-skip-permissions"), settings)


@pytest.mark.parametrize("change", [{"model": "--yolo"}, {"model": 3}, {"diff": "yes"}])
def test_a_command_with_an_odd_model_or_diff_is_never_run(change):
    assert not sr._sane(command(**change))
    assert sr._sane(command(model="sonnet", diff=True))


def test_a_model_this_computer_does_not_offer_is_refused_in_words(paired, hub):
    hub.offer(command(model="gpt-unknown"))
    found = runner(paired)
    found.step(0)
    found.join(10)
    (ended,) = hub.events
    assert ended["event"] == "failed" and "no model gpt-unknown" in ended["detail"]


# --- The worktree's diff ------------------------------------------------------------------


@pytest.fixture
def raced(paired, repo, hub, tmp_path):
    """A race run's worktree, made by the runner from main, with some work in it."""
    with_origin(repo, tmp_path)
    Path(repo, ".gitignore").write_text(".env\n")
    Path(repo, "app.py").write_text("print('a')\nprint('b')\n")
    git(repo, "add", ".")
    git(repo, *GIT_ID, "commit", "-q", "-m", "app")
    found = runner(paired)
    path = sr.folder_for(found, command(branch="race/abc123-1"))
    return found, path


def test_the_diff_holds_commits_edits_and_new_files_never_ignored_ones(raced):
    found, path = raced
    Path(path, "committed.txt").write_text("one\n")
    git(path, "add", "committed.txt")
    git(path, *GIT_ID, "commit", "-q", "-m", "work")
    Path(path, "app.py").write_text("print('a')\nprint('c')\n")
    Path(path, "notes.md").write_text(f"token {SECRET}\nsecond\n")
    Path(path, ".env").write_text(f"KEY={SECRET}\n")
    diff = sr.worktree_diff(found.files, path)
    assert diff is not None and sr.HEX_COMMIT.fullmatch(diff["base"])
    by_path = {f["path"]: f for f in diff["files"]}
    assert set(by_path) == {"app.py", "committed.txt", "notes.md"}
    assert by_path["committed.txt"]["status"] == "added"
    assert by_path["app.py"]["status"] == "modified"
    assert (by_path["app.py"]["additions"], by_path["app.py"]["deletions"]) == (1, 1)
    assert by_path["app.py"]["patch"].startswith("@@ ")
    assert by_path["notes.md"]["additions"] == 2
    assert SECRET not in json.dumps(diff), "redacted on the computer"
    assert diff["truncated"] is False


def test_a_removed_and_a_renamed_file_say_so(raced):
    found, path = raced
    git(path, "mv", "app.py", "main.py")
    git(path, *GIT_ID, "commit", "-q", "-m", "rename")
    Path(path, ".gitignore").unlink()
    diff = sr.worktree_diff(found.files, path)
    by_path = {f["path"]: f for f in diff["files"]}
    assert by_path["main.py"]["status"] == "renamed"
    assert by_path["main.py"]["previous_path"] == "app.py"
    assert by_path[".gitignore"]["status"] == "removed"


def test_patches_past_the_budget_are_listed_without_lines(raced, monkeypatch):
    found, path = raced
    monkeypatch.setattr(sr, "DIFF_CHARS", 40)
    Path(path, "big.txt").write_text("x" * 100 + "\n")
    diff = sr.worktree_diff(found.files, path)
    (big,) = [f for f in diff["files"] if f["path"] == "big.txt"]
    assert big["patch"] is None and big["additions"] == 1 and diff["truncated"] is True


def test_no_diff_outside_a_worktree_the_runner_made(paired, repo, tmp_path):
    with_origin(repo, tmp_path)
    assert sr.worktree_diff(paired, str(repo)) is None


def test_a_race_command_sends_its_diff_with_its_last_event(
    paired, hub, repo, tmp_path, fake_claude
):
    script, _ = fake_claude
    with_origin(repo, tmp_path)
    hub.offer(command(branch="race/abc123-2", diff=True, model="sonnet"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    last = hub.events[-1]
    assert last["event"] == "done"
    assert last["diff"]["files"] == [] and sr.HEX_COMMIT.fullmatch(last["diff"]["base"])
    assert all("diff" not in e for e in hub.events[:-1])


def test_a_plain_command_sends_no_diff(paired, hub, repo, tmp_path, fake_claude):
    script, _ = fake_claude
    with_origin(repo, tmp_path)
    hub.offer(command(branch="feat/x"))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == "done" and "diff" not in hub.events[-1]
