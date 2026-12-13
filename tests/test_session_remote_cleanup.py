"""The worktree clean-up's preview and archive script (clients/session_upload/session_remote.py,
docs/sessions.md): a dry run is the same pass up to its last step, the removal switch is this
computer's own, and an archive script runs before a removal, its failure keeping the worktree."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import BRANCH, command, runner, sr, with_origin

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo
made = base.made


def set_archive(files, script: str | None, timeout: int | None = None) -> None:
    config = sr.load_config(files)
    entry: dict = {}
    if script is not None:
        entry["archive"] = script
    if timeout is not None:
        entry["archive_timeout"] = timeout
    config["worktree_setup"] = {"widgets": entry}
    sr.save_config(files, config)


def fresh(files):
    return runner(files)


def py(code: str) -> str:
    return f'"{sys.executable}" -c "{code}"'


def test_a_dry_run_removes_nothing_and_says_what_the_next_pass_removes(made, hub):
    found, path = made
    key = sr.worktree_id(path)
    preview = sr.tidy(found, dry_run=True)
    assert preview == {"reported": 1, "removed": [], "would_remove": [key], "kept": {}}
    assert Path(path).exists() and sr.made_worktrees(found.files).keys() == {key}
    # The same function, then for real: exactly what the preview said.
    assert sr.tidy(found)["removed"] == preview["would_remove"]
    assert not Path(path).exists()


def test_a_dry_run_says_why_each_kept_worktree_stays(made, hub):
    found, path = made
    Path(path, "draft.txt").write_text("not yet\n")
    preview = sr.tidy(found, dry_run=True)
    assert preview["would_remove"] == []
    assert preview["kept"] == {sr.worktree_id(path): "uncommitted"}
    hub.remove_all = False
    Path(path, "draft.txt").unlink()
    preview = sr.tidy(found, dry_run=True)
    assert preview["would_remove"] == [] and Path(path).exists()


def test_the_removal_switch_is_this_computers_own(made, hub, paired, capsys):
    found, path = made
    assert sr.cleanup_on(found.config)
    assert sr.main(["cleanup", "off"], paired) == 0
    off = runner(paired)
    assert not sr.cleanup_on(off.config)
    assert off.report(0)["cleanup"] == "off"
    done = sr.tidy(off)
    assert done["removed"] == [] and done["would_remove"] == [sr.worktree_id(path)]
    assert Path(path).exists() and hub.worktrees, "a pass still reports for the app's preview"
    assert sr.main(["cleanup", "on"], paired) == 0
    assert runner(paired).report(0)["cleanup"] == "on"
    assert sr.tidy(runner(paired))["removed"] == [sr.worktree_id(path)]


def test_the_dry_run_command_prints_the_verdicts(made, hub, paired, capsys):
    found, path = made
    assert sr.main(["tidy", "--dry-run"], paired) == 0
    out = capsys.readouterr().out
    assert "Nothing removed (dry run)" in out and f"would remove  widgets  {BRANCH}" in out
    assert Path(path).exists()


def test_the_hub_cannot_set_the_switch_or_the_script(made, paired):
    found, _ = made
    found.hub.call = lambda *a, **k: {"cleanup": "off", "archive": "rm -rf ~", "worktrees": []}
    assert sr.cleanup_on(found.config)
    assert sr.worktree_settings(found.config, "widgets")["archive"] is None


def test_the_archive_script_runs_before_the_removal(made, hub, paired):
    found, path = made
    set_archive(
        paired,
        py(
            "import os;open(os.path.join(os.environ['LINEUP_ARCHIVE_DIR'],'seen'),'w')"
            ".write(os.path.exists(os.getcwd()) and 'here' or 'gone')"
        ),
    )
    found = fresh(paired)
    key = sr.worktree_id(path)
    assert sr.tidy(found)["removed"] == [key]
    assert (paired.archive_logs / key / "seen").read_text() == "here"
    assert not Path(path).exists()
    assert hub.worktrees[0]["worktrees"][0]["archive"] == "pending"


def test_a_failing_archive_script_keeps_the_worktree(made, hub, paired):
    found, path = made
    set_archive(paired, py("import sys;sys.exit(3)"))
    found = fresh(paired)
    assert sr.tidy(found)["removed"] == [] and Path(path).exists()
    assert "archive script failed (exit 3)" in paired.log.read_text()
    key = sr.worktree_id(path)
    assert "archive_failed" in sr.made_worktrees(paired)[key]
    # Within the retry delay: reported as failed, the script is not run again.
    before = (paired.archive_logs / f"{key}.log").stat().st_mtime_ns
    assert sr.tidy(found, dry_run=True)["kept"] == {key: "failed"}
    assert sr.tidy(found)["removed"] == []
    assert hub.worktrees[-1]["worktrees"][0]["archive"] == "failed"
    assert (paired.archive_logs / f"{key}.log").stat().st_mtime_ns == before


def test_a_timed_out_archive_script_keeps_the_worktree(made, hub, paired):
    found, path = made
    set_archive(paired, py("import time;time.sleep(30)"), timeout=1)
    found = fresh(paired)
    assert sr.tidy(found)["removed"] == [] and Path(path).exists()
    assert "archive script stopped after 1 s" in paired.log.read_text()
    assert sr.tidy(found, dry_run=True)["kept"] == {sr.worktree_id(path): "timeout"}


def test_a_failed_script_is_tried_again_after_the_delay(made, hub, paired, monkeypatch):
    found, path = made
    set_archive(paired, py("import sys;sys.exit(1)"))
    found = fresh(paired)
    sr.tidy(found)
    entry = sr.made_worktrees(paired)[sr.worktree_id(path)]
    later = entry["archive_failed"]["at"] + sr.ARCHIVE_RETRY + 1
    assert sr.archive_state(entry, found.config, later) == "pending"
    assert sr.archive_state(entry, found.config, later - 10) == "failed"
    set_archive(paired, py("pass"))
    assert sr.archive_state(entry, sr.load_config(paired), later - 10) == "failed"
    assert sr.archive_state(entry, {"repos": {}}, later) is None


def test_the_script_is_set_here_and_only_here(paired, capsys):
    assert (
        sr.main(
            ["setup", "widgets", "--archive-script", "cp -r . ~/saved", "--archive-timeout", "20"],
            paired,
        )
        == 0
    )
    out = capsys.readouterr().out
    assert "Archive script     cp -r . ~/saved" in out and "Archive timeout    20 s" in out
    settings = sr.worktree_settings(sr.load_config(paired), "widgets")
    assert settings["archive"] == "cp -r . ~/saved" and settings["archive_timeout"] == 20
    assert sr.main(["setup", "widgets", "--archive-timeout", "0"], paired) == 2
    assert sr.main(["setup", "widgets", "--archive-script", "  "], paired) == 2
    assert sr.main(["setup", "widgets", "--no-archive-script"], paired) == 0
    assert sr.worktree_settings(sr.load_config(paired), "widgets")["archive"] is None
    sr.main(["setup", "widgets", "--archive-script", "x"], paired)
    sr.main(["disallow", "widgets"], paired)
    assert "worktree_setup" not in json.dumps(sr.load_config(paired)) or (
        sr.worktree_settings(sr.load_config(paired), "widgets")["archive"] is None
    )


def test_the_status_shows_the_switch(paired, capsys):
    assert sr.main(["cleanup"], paired) == 0
    assert "Worktree clean-up: on" in capsys.readouterr().out
    sr.main(["cleanup", "off"], paired)
    sr.main(["status"], paired)
    assert "Worktree clean-up off" in capsys.readouterr().out


@pytest.mark.parametrize("removal", ["on", "off"])
def test_the_poll_says_where_the_switch_stands(paired, removal):
    sr.main(["cleanup", removal], paired)
    assert runner(paired).report(0)["cleanup"] == removal
    assert command() and with_origin
