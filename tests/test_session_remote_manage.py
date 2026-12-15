"""Managing the worktrees from the app on the computer (clients/session_upload/session_remote.py,
docs/hub-api.md §8.13): the list with size and git state, Remove now after the archive script,
force for lost work, the branches kept and Delete branch, and the switch that is its own."""

from __future__ import annotations

import sys
import time
from pathlib import Path

import test_session_remote as base
from test_session_remote import BRANCH, _git, commit_in, runner, sr

paired, hub, files, repo, made = base.paired, base.hub, base.files, base.repo, base.made
local_branches = base.local_branches


def ask(found, kind, target=None, force=False):
    return sr.answer_manage(
        found, {"id": "wm_0000000000000001", "kind": kind, "target": target, "force": force}
    )


def only(found):
    (item,) = ask(found, "list")["inventory"]["worktrees"]
    return item


def archive_script(files, marker: Path, exit_code: int = 0) -> None:
    code = f"open(r'{marker}', 'w').write('ran'); raise SystemExit({exit_code})"
    config = sr.load_config(files)
    config["worktree_setup"] = {"widgets": {"archive": f'"{sys.executable}" -c "{code}"'}}
    sr.save_config(files, config)


def test_the_list_shows_size_state_sessions_and_activity(made):
    found, path = made
    item = only(found)
    assert item["id"] == sr.worktree_id(path) and item["branch"] == BRANCH
    assert item["name"] == Path(path).name and item["made_branch"] is True
    assert item["local"] == "clean" and item["uncommitted"] == 0 and item["unpushed"] == 0
    assert item["size_bytes"] > 0 and item["size_complete"] is True
    assert item["last_activity"].endswith("Z") and "path" not in item
    Path(path, "draft.txt").write_text("not yet\n")
    assert only(found)["local"] == "uncommitted" and only(found)["uncommitted"] == 1


def test_remove_now_runs_the_archive_script_first_then_frees_the_disk_and_the_branch(
    made, paired, repo, tmp_path
):
    found, path = made
    marker = tmp_path / "archived"
    archive_script(paired, marker)
    found = runner(paired)
    done = ask(found, "remove", sr.worktree_id(path))
    assert done["result"] == "done" and done["freed_bytes"] > 0 and done["branch_kept"] is False
    assert marker.read_text() == "ran"
    assert not Path(path).exists() and BRANCH not in local_branches(repo)
    assert sr.made_worktrees(paired) == {}


def test_a_failing_archive_script_keeps_the_worktree(made, paired, tmp_path):
    found, path = made
    archive_script(paired, tmp_path / "archived", exit_code=3)
    done = ask(runner(paired), "remove", sr.worktree_id(path))
    assert done["result"] == "refused" and done["code"] == "archive_failed"
    assert Path(path).exists()
    forced = ask(runner(paired), "remove", sr.worktree_id(path), force=True)
    assert forced["result"] == "done" and not Path(path).exists()


def test_lost_work_asks_again_and_force_removes_it_keeping_unpushed_commits(made, repo):
    found, path = made
    key = sr.worktree_id(path)
    commit_in(path, "b.txt", push=False)
    Path(path, "draft.txt").write_text("not yet\n")
    refused = ask(found, "remove", key)
    assert refused["result"] == "refused" and refused["code"] == "needs_force"
    assert refused["lost"] == {"uncommitted": 1, "unpushed": 1, "ignored_files": 0}
    assert Path(path).exists()
    done = ask(found, "remove", key, force=True)
    assert done["result"] == "done" and done["branch_kept"] is True
    assert not Path(path).exists() and BRANCH in local_branches(repo)
    (kept,) = ask(found, "list")["inventory"]["branches"]
    assert kept["branch"] == BRANCH and kept["commits"] == 1 and kept["id"].startswith("br_")
    gone = ask(found, "delete_branch", kept["id"])
    assert gone["result"] == "done" and BRANCH not in local_branches(repo)
    assert ask(found, "list")["inventory"]["branches"] == []


def test_a_kept_branch_checked_out_in_a_worktree_is_not_deleted(made, repo):
    found, path = made
    commit_in(path, "b.txt", push=False)
    ask(found, "remove", sr.worktree_id(path), force=True)
    (kept,) = ask(found, "list")["inventory"]["branches"]
    again = sr.worktree_path(str(repo), BRANCH)
    _git(repo, "worktree", "add", again, BRANCH)
    refused = ask(found, "delete_branch", kept["id"])
    assert refused["result"] == "refused" and refused["code"] == "checked_out"
    assert BRANCH in local_branches(repo)


def test_a_session_working_there_is_never_removed_even_forced(made, monkeypatch):
    found, path = made
    monkeypatch.setattr(sr, "_in_use", lambda *args: True)
    done = ask(found, "remove", sr.worktree_id(path), force=True)
    assert done["result"] == "refused" and done["code"] == "open_session"
    assert Path(path).exists()


def test_the_manual_switch_is_its_own_and_cleanup_keeps_the_automatic_one(made, paired, capsys):
    found, path = made
    key = sr.worktree_id(path)
    assert sr.manage_on(found.config) and found.report(0)["manage"] == "on"
    assert sr.main(["manage", "off"], paired) == 0
    off = runner(paired)
    assert off.report(0)["manage"] == "off" and off.report(0)["cleanup"] == "on"
    refused = ask(off, "remove", key, force=True)
    assert refused["result"] == "refused" and refused["code"] == "manage_off"
    assert Path(path).exists()
    assert sr.main(["cleanup", "off"], paired) == 0
    assert sr.main(["manage", "on"], paired) == 0
    on = runner(paired)
    assert on.report(0)["cleanup"] == "off" and on.report(0)["manage"] == "on"
    assert ask(on, "remove", key)["result"] == "done"
    assert "Manual removal" in sr.render_status(paired, sr.load_config(paired))


def test_only_what_the_runner_recorded_and_made_there_is_touched(made, tmp_path):
    found, path = made
    assert ask(found, "remove", "wt_ffffffffffffffff")["code"] == "not_found"
    assert ask(found, "remove", "../../etc")["code"] == "invalid"
    assert ask(found, "delete_branch", "br_ffffffffffffffff")["code"] == "not_found"
    assert ask(found, "frobnicate")["code"] == "invalid"
    stray = tmp_path / "elsewhere"
    stray.mkdir()
    (stray / "keep.txt").write_text("mine\n")
    key = sr.worktree_id(path)
    record = sr.made_worktrees(found.files)
    record[key]["path"] = str(stray)
    sr._save_worktrees(found.files, record)
    assert ask(found, "remove", key)["code"] == "not_found"
    assert (stray / "keep.txt").exists() and ask(found, "list")["inventory"]["worktrees"] == []


def test_a_request_is_done_and_answered_to_the_hub(made, hub):
    found, path = made
    seen = []
    found.hub.call = lambda method, route, body=None, seconds=0: seen.append((route, body))
    found.worktrees_requested(
        [
            {
                "id": "wm_0000000000000002",
                "kind": "remove",
                "target": sr.worktree_id(path),
                "force": False,
            }
        ]
    )
    for _ in range(100):
        if seen:
            break
        time.sleep(0.05)
    route, body = seen[0]
    assert route == "/sessions/remote/runner/worktree-requests/wm_0000000000000002"
    assert body["result"] == "done" and not Path(path).exists()
    found.worktrees_requested("nonsense")
    found.worktrees_requested([{"id": "../x", "kind": "remove"}, 7])
