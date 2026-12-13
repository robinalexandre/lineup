"""A new worktree of the session runner made ready to work: .worktreeinclude's copies, the
shared folders' links, the setup script, and the cleanup that never goes through a link.
Real git repositories and a fake hub, as in test_session_remote.py."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
import test_session_remote as base
from test_session_remote import BRANCH, GIT_ID, _git, command, runner, sr, with_origin

# The fixtures of the runner's own tests.
hub, files, repo, paired, fake_claude = (
    base.hub,
    base.files,
    base.repo,
    base.paired,
    base.fake_claude,
)

LEFT_PAD = "module.exports = (s, n) => String(s).padStart(n, '0');\n"
NODE_TEST = (
    "const pad = require('left-pad');\n"
    "if (pad('1', 3) !== '001') process.exit(1);\n"
    "console.log('tests pass');\n"
)


def commit_all(folder: Path, message: str = "work") -> None:
    _git(folder, "add", "-A")
    _git(folder, *GIT_ID, "commit", "-q", "-m", message)


def node_project(repo: Path, tmp_path: Path) -> None:
    """A Node project as a clone of a remote: its dependencies installed in the main
    checkout only, a local .env and a .worktreeinclude that names it."""
    with_origin(repo, tmp_path)
    (repo / ".gitignore").write_text("node_modules/\n.env\n*.local.json\nsecrets/\n")
    (repo / "package.json").write_text('{"name": "widgets", "scripts": {"test": "node t.js"}}')
    (repo / "package-lock.json").write_text('{"lockfileVersion": 3}\n')
    (repo / "t.js").write_text(NODE_TEST)
    (repo / ".worktreeinclude").write_text("# local settings\n.env\n*.local.json\nsecrets/\n")
    commit_all(repo, "a node project")
    _git(repo, "push", "-q", "origin", "main")
    (repo / "node_modules" / "left-pad").mkdir(parents=True)
    (repo / "node_modules" / "left-pad" / "index.js").write_text(LEFT_PAD)
    (repo / ".env").write_text("API_URL=http://192.0.2.10\n")


def settings_of(files, **setup) -> None:
    config = sr.load_config(files)
    config["worktree_setup"] = {"widgets": setup}
    sr.save_config(files, config)


def worktree_status(path: str) -> str:
    done = subprocess.run(
        ["git", "-C", path, "status", "--porcelain"], capture_output=True, text=True, check=True
    )
    return done.stdout


# --- .worktreeinclude ------------------------------------------------------------------


def test_the_patterns_read_as_gitignore_s():
    rules, refused = sr.include_rules(
        "# comment\n\n.env\nconfig/*.json\n!config/public.json\n**/secrets.yml\ncerts/\n/top.txt\n"
    )
    assert refused == []
    assert sr.included(rules, ".env") and sr.included(rules, "app/.env")
    assert sr.included(rules, "config/local.json")
    assert not sr.included(rules, "config/public.json")
    assert not sr.included(rules, "config/deep/local.json")
    assert sr.included(rules, "a/b/secrets.yml") and sr.included(rules, "secrets.yml")
    # A folder named takes everything in it; a file of that name is not a folder.
    assert sr.included(rules, "certs/ca/root.pem")
    assert not sr.included(rules, "certs")
    # A leading slash anchors to the repository's root, as in .gitignore.
    assert sr.included(rules, "top.txt") and not sr.included(rules, "sub/top.txt")


@pytest.mark.parametrize(
    "line",
    ["../secret.env", "config/../../x", "~/.ssh/id_ed25519", "C:/Users/x/.env", "..\\x", "!../x"],
)
def test_a_line_that_leaves_the_repository_is_refused(line):
    rules, refused = sr.include_rules(f"{line}\n.env\n")
    assert refused == [line] and len(rules) == 1


def test_the_included_ignored_files_are_copied(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    (repo / "app.local.json").write_text('{"debug": true}')
    (repo / "secrets").mkdir()
    (repo / "secrets" / "ca.pem").write_text("pem")
    # Under a folder an install makes: never looked into.
    (repo / "node_modules" / "left-pad" / ".env").write_text("NOT=copied")
    # A link out of the repository is never followed, even ignored and named.
    elsewhere = tmp_path / "elsewhere"
    elsewhere.mkdir()
    (elsewhere / "id.local.json").write_text("private")
    (repo / "linked.local.json").symlink_to(elsewhere / "id.local.json")
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert (path / ".env").read_text() == "API_URL=http://192.0.2.10\n"
    assert (path / "app.local.json").exists() and (path / "secrets" / "ca.pem").exists()
    assert not (path / "linked.local.json").exists()
    entry = next(iter(sr.made_worktrees(paired).values()))
    assert set(entry["copied"]) == {".env", "app.local.json", "secrets/ca.pem"}
    # Nothing it copied shows as a change to commit.
    assert worktree_status(str(path)) == ""


def test_a_file_already_in_the_worktree_is_never_overwritten(repo, tmp_path):
    (repo / ".env").write_text("main")
    target = tmp_path / "wt"
    target.mkdir()
    (target / ".env").write_text("branch")
    copied, skipped = sr.copy_included(str(repo), str(target), [".env", "../outside", "/abs"])
    assert copied == {} and skipped == [".env", "../outside", "/abs"]
    assert (target / ".env").read_text() == "branch"


def test_a_copy_never_goes_through_a_link_out_of_the_worktree(repo, tmp_path):
    (repo / "conf").mkdir()
    (repo / "conf" / "a.env").write_text("x")
    target, elsewhere = tmp_path / "wt", tmp_path / "elsewhere"
    target.mkdir()
    elsewhere.mkdir()
    (target / "conf").symlink_to(elsewhere)
    copied, skipped = sr.copy_included(str(repo), str(target), ["conf/a.env"])
    assert copied == {} and skipped == ["conf/a.env"]
    assert list(elsewhere.iterdir()) == []


def test_without_a_worktreeinclude_nothing_is_copied(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    (repo / ".worktreeinclude").unlink()
    commit_all(repo)
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert not (path / ".env").exists()


def test_the_copies_can_be_turned_off_here(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    settings_of(paired, include=False)
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert not (path / ".env").exists()


# --- Shared folders --------------------------------------------------------------------


def test_a_new_worktree_of_a_node_project_runs_its_tests_without_an_install(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    link = path / "node_modules"
    assert link.is_symlink() and link.resolve() == (repo / "node_modules").resolve()
    assert (link / "left-pad" / "index.js").read_text() == LEFT_PAD
    # git sees no new file: `node_modules/` names folders only, so the link is excluded.
    assert worktree_status(str(path)) == ""
    exclude = (repo / ".git" / "info" / "exclude").read_text()
    assert sr.EXCLUDE_MARK in exclude and "/node_modules" in exclude.splitlines()
    entry = next(iter(sr.made_worktrees(paired).values()))
    assert entry["links"] == {"node_modules": os.path.realpath(repo / "node_modules")}
    node = shutil.which("node")
    if node:
        done = subprocess.run([node, "t.js"], cwd=path, capture_output=True, text=True)
        assert done.returncode == 0 and "tests pass" in done.stdout


def test_a_branch_with_other_dependencies_gets_no_link(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    _git(repo, "checkout", "-q", "-b", "feat/deps")
    (repo / "package-lock.json").write_text('{"lockfileVersion": 3, "packages": {"x": {}}}\n')
    commit_all(repo, "a dependency")
    _git(repo, "checkout", "-q", "main")
    path = Path(sr.folder_for(runner(paired), command(branch="feat/deps")))
    assert not (path / "node_modules").exists()
    assert "node_modules: its dependencies differ on this branch" in paired.log.read_text()


def test_a_venv_with_an_editable_install_of_the_checkout_is_not_shared(paired, repo, tmp_path):
    with_origin(repo, tmp_path)
    (repo / ".gitignore").write_text(".venv/\n")
    (repo / "pyproject.toml").write_text('[project]\nname = "widgets"\n')
    commit_all(repo)
    site = repo / ".venv" / "lib" / "python3.12" / "site-packages"
    site.mkdir(parents=True)
    (site / "__editable__.widgets-0.1.pth").write_text(str(repo / "src") + "\n")
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert not (path / ".venv").exists()
    assert "an editable install points at the main checkout" in paired.log.read_text()
    # Without one, the same .venv is shared.
    (site / "__editable__.widgets-0.1.pth").unlink()
    other = Path(sr.folder_for(runner(paired), command(branch="feat/other")))
    assert (other / ".venv").is_symlink() and worktree_status(str(other)) == ""


def test_the_shared_folders_can_be_named_or_turned_off(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    settings_of(paired, link=[])
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert not (path / "node_modules").exists()
    assert sr.worktree_settings(
        {"worktree_setup": {"widgets": {"link": ["web/node_modules", "../x", "/abs", "a\\b"]}}},
        "widgets",
    )["link"] == ["web/node_modules"]


def test_with_a_setup_script_no_folder_is_shared(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    # Even a hand-written remote.json that lists folders: the script installs instead, and
    # an install through a link would act on the main checkout's folder.
    settings_of(paired, script="touch installed", link=["node_modules"])
    assert sr.worktree_settings(sr.load_config(paired), "widgets")["link"] == []
    found = runner(paired)
    added: list[tuple[str, str, str]] = []
    path = Path(sr.folder_for(found, command(branch=BRANCH), lambda *made: added.append(made)))
    assert not (path / "node_modules").exists()
    assert sr.run_setup_script(paired, found.config, *added[0]) == "done"
    assert (path / "installed").exists()
    assert next(iter(sr.made_worktrees(paired).values()))["links"] == {}
    assert (repo / "node_modules" / "left-pad" / "index.js").read_text() == LEFT_PAD


def test_the_command_line_refuses_shared_folders_with_a_script(paired, capsys):
    assert sr.main(["setup", "widgets", "--script", "npm ci", "--link", "node_modules"], paired)
    assert "npm ci empties it" in capsys.readouterr().err
    assert sr.worktree_settings(sr.load_config(paired), "widgets")["script"] is None
    assert sr.main(["setup", "widgets", "--script", "npm ci"], paired) == 0
    assert "none (a setup script is set)" in capsys.readouterr().out
    assert sr.main(["setup", "widgets", "--link", "node_modules"], paired) == 2
    assert sr.main(["setup", "widgets", "--no-script", "--link", "node_modules"], paired) == 0
    settings = sr.worktree_settings(sr.load_config(paired), "widgets")
    assert settings["script"] is None and settings["link"] == ["node_modules"]
    assert sr.main(["setup", "widgets", "--script", "npm ci"], paired) == 2
    assert sr.main(["setup", "widgets", "--script", "npm ci", "--no-link"], paired) == 0


def test_on_windows_a_junction_stands_in_for_a_link(monkeypatch, tmp_path):
    source, target = tmp_path / "source", tmp_path / "target"
    source.mkdir()
    real_symlink = os.symlink

    def refused(*args, **kwargs):
        raise OSError("A required privilege is not held by the client")

    monkeypatch.setattr(sr.os, "symlink", refused)
    monkeypatch.delitem(sys.modules, "_winapi", raising=False)
    monkeypatch.setitem(sys.modules, "_winapi", SimpleNamespace())
    assert sr.make_link(str(source), str(target), windows=True) is None
    assert sr.make_link(str(source), str(target), windows=False) is None
    junction = SimpleNamespace(CreateJunction=lambda s, t: real_symlink(s, t))
    monkeypatch.setitem(sys.modules, "_winapi", junction)
    assert sr.make_link(str(source), str(target), windows=True) == "junction"
    assert sr.is_link(str(target))


def test_a_folder_that_cannot_be_linked_is_skipped_with_a_line(monkeypatch, paired, repo, tmp_path):
    node_project(repo, tmp_path)
    monkeypatch.setattr(sr, "make_link", lambda *args, **kwargs: None)
    path = Path(sr.folder_for(runner(paired), command(branch=BRANCH)))
    assert not (path / "node_modules").exists()
    assert "node_modules: no link or junction could be made here" in paired.log.read_text()


# --- The setup script ------------------------------------------------------------------


def test_no_script_runs_unless_set_on_this_computer(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    (repo / "setup.sh").write_text("touch ran\n")
    commit_all(repo)
    added: list[tuple[str, str, str]] = []
    found = runner(paired)
    # A field the hub might add to a command is never read as a script.
    path = sr.folder_for(
        found, command(branch=BRANCH, script="sh setup.sh"), lambda *made: added.append(made)
    )
    assert sr.run_setup_script(paired, found.config, *added[0]) is None
    assert not Path(path, "ran").exists()
    assert not paired.setup_logs.exists()


def test_the_script_runs_in_the_new_worktree_and_its_output_is_kept(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    settings_of(paired, script='echo "installing in $LINEUP_WORKTREE"; touch ready')
    found = runner(paired)
    added: list[tuple[str, str, str]] = []
    path = sr.folder_for(found, command(branch=BRANCH), lambda *made: added.append(made))
    assert added == [("widgets", str(repo), path)]
    assert sr.run_setup_script(paired, found.config, *added[0]) == "done"
    assert Path(path, "ready").exists()
    output = (paired.setup_logs / f"{sr.worktree_id(path)}.log").read_text()
    assert output.startswith("$ echo") and f"installing in {path}" in output
    assert "setup script done" in paired.log.read_text()


def test_a_script_past_its_timeout_is_stopped(paired, repo, tmp_path):
    settings_of(paired, script="echo started; sleep 30", timeout=1)
    worktree = tmp_path / "wt"
    worktree.mkdir()
    config = sr.load_config(paired)
    began = time.monotonic()
    ending = sr.run_setup_script(paired, config, "widgets", str(repo), str(worktree))
    assert ending == "stopped after 1 s" and time.monotonic() - began < 15
    log = paired.log.read_text()
    assert "setup script stopped after 1 s" in log and "started" in log


def test_a_stop_from_the_app_ends_the_script(paired, repo, tmp_path):
    settings_of(paired, script="sleep 30")
    worktree = tmp_path / "wt"
    worktree.mkdir()
    config = sr.load_config(paired)
    ending = sr.run_setup_script(paired, config, "widgets", str(repo), str(worktree), lambda: True)
    assert ending == "stopped from the app"


def test_a_failed_script_is_logged_and_the_session_still_starts(
    paired, hub, repo, tmp_path, fake_claude
):
    script, record = fake_claude
    node_project(repo, tmp_path)
    settings_of(paired, script="echo npm ERR! missing; exit 3")
    hub.offer(command(branch=BRANCH))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    assert json.loads(record.read_text())["cwd"].endswith("lineup-feat-export-csv")
    assert [e["event"] for e in hub.events][-1] == "done"
    assert "setup script failed (exit 3)" in paired.log.read_text()


def test_the_settings_are_set_on_the_command_line_only(paired, repo, capsys):
    assert sr.main(["setup", "widgets", "--script", "npm ci", "--timeout", "120"], paired) == 0
    assert "npm ci" in capsys.readouterr().out
    config = sr.load_config(paired)
    assert sr.worktree_settings(config, "widgets")["script"] == "npm ci"
    assert sr.worktree_settings(config, "widgets")["timeout"] == 120
    assert sr.main(["setup", "widgets", "--link", "../x"], paired) == 2
    assert sr.main(["setup", "gadgets", "--script", "x"], paired) == 2
    assert sr.main(["setup", "widgets", "--no-script"], paired) == 0
    assert sr.worktree_settings(sr.load_config(paired), "widgets")["script"] is None
    # A folder taken back loses its script: allowed again, nothing runs until set again.
    sr.main(["setup", "widgets", "--script", "npm ci"], paired)
    sr.main(["disallow", "widgets"], paired)
    sr.main(["allow", str(repo), "--name", "widgets"], paired)
    assert sr.worktree_settings(sr.load_config(paired), "widgets")["script"] is None


def test_odd_settings_fall_back_to_the_defaults():
    config = {"worktree_setup": {"widgets": {"script": "  ", "timeout": 0, "include": "no"}}}
    assert sr.worktree_settings(config, "widgets") == {
        "include": True,
        "link": None,
        "script": None,
        "timeout": sr.SETUP_TIMEOUT,
        "archive": None,
        "archive_timeout": sr.ARCHIVE_TIMEOUT,
    }
    assert sr.worktree_settings({"worktree_setup": "x"}, "widgets")["script"] is None


# --- The cleanup, consistent with what the setup made -----------------------------------


@pytest.fixture
def ready(paired, repo, hub, tmp_path):
    """A worktree made ready: .env copied, node_modules linked, nothing to commit."""
    node_project(repo, tmp_path)
    found = runner(paired)
    path = sr.folder_for(found, command(branch=BRANCH))
    return found, path


def test_a_ready_worktree_goes_and_the_shared_folder_stays(ready, repo, paired):
    found, path = ready
    assert sr.tidy(found)["removed"] == [sr.worktree_id(path)]
    assert not Path(path).exists()
    # The link went as a link: the main checkout's folder is whole.
    assert (repo / "node_modules" / "left-pad" / "index.js").read_text() == LEFT_PAD
    assert (repo / ".env").exists()


def test_a_copied_file_changed_in_the_worktree_keeps_it(ready, hub):
    found, path = ready
    Path(path, ".env").write_text("API_URL=http://192.0.2.99\n")
    assert sr.lost_if_removed(path, next(iter(sr.made_worktrees(found.files).values()))) == [".env"]
    assert sr.tidy(found)["removed"] == []
    assert hub.worktrees[-1]["worktrees"][0]["local"] == "ignored_files"


def test_a_link_turned_into_a_folder_is_judged_as_one(ready, hub):
    found, path = ready
    link = Path(path, "node_modules")
    link.unlink()
    (link / "x").mkdir(parents=True)
    # node_modules is made again by an install: it may go, as before the setup.
    assert sr.tidy(found)["removed"] == [sr.worktree_id(path)]


def test_a_removal_git_refuses_puts_the_links_back(ready, repo):
    found, path = ready
    entry = next(iter(sr.made_worktrees(found.files).values()))
    Path(path, "draft.txt").write_text("not yet\n")
    assert sr.remove_worktree(found, entry, path) is False
    assert Path(path, "node_modules").is_symlink()
    assert (repo / "node_modules" / "left-pad" / "index.js").exists()


def test_only_links_are_taken_away(ready, repo):
    found, path = ready
    entry = next(iter(sr.made_worktrees(found.files).values()))
    # A record that names a real folder, or a path out of the worktree, takes nothing.
    entry["links"] = {"t.js": "x", "../../..": "x", "node_modules": entry["links"]["node_modules"]}
    assert set(sr.unlink_shared(path, entry)) == {"node_modules"}
    assert Path(path, "t.js").exists() and (repo / "node_modules" / "left-pad").exists()
