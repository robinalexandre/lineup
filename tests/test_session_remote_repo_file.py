"""The repository's .lineup/worktree.yaml (runner 1.16): data until approved on the computer,
bound to its SHA-256, never read for a pull request head that may be a fork; sparse presets;
per-folder variables that are injected and never written. Real git repositories, as in
test_session_remote_setup.py."""

from __future__ import annotations

import json
import os
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import BRANCH, GIT_ID, _git, command, runner, sr, with_origin

hub, files, repo, paired = base.hub, base.files, base.repo, base.paired

GOOD = """\
# Lineup worktree setup
setup: |
  echo installing
  touch ran
archive: touch /dev/null
timeout: 120
include: true
link: [node_modules]
sparse:
  web: [web, docs]
  api:
    - src/api
"""
SECRET = "s3cr3t-value-123"


def commit_all(folder: Path, message: str = "work") -> None:
    _git(folder, "add", "-A")
    _git(folder, *GIT_ID, "commit", "-q", "-m", message)


def project(repo: Path, tmp_path: Path, text: str = GOOD) -> None:
    with_origin(repo, tmp_path)
    for folder in ("web", "docs", "api", "src/api"):
        (repo / folder).mkdir(parents=True, exist_ok=True)
        (repo / folder / "f.txt").write_text(folder)
    (repo / ".lineup").mkdir()
    (repo / ".lineup" / "worktree.yaml").write_text(text)
    commit_all(repo)
    _git(repo, "push", "-q", "origin", "main")


def approve(found, monkeypatch, answer: str = "y") -> int:
    monkeypatch.setattr("builtins.input", lambda *_: answer)
    return sr.main(["setup", "widgets", "--approve-repo-file"], found)


def started(found, **extra):
    added: list[tuple[str, str, str]] = []
    path = sr.folder_for(runner(found), command(branch=BRANCH, **extra), lambda *m: added.append(m))
    return path, added


def run_script(found, added) -> str | None:
    return sr.run_setup_script(found, sr.load_config(found), *added[0])


# --- The file's own syntax ---------------------------------------------------------------


def test_a_setup_file_is_read_and_checked():
    settings = sr.repo_file_settings(sr.parse_repo_yaml(GOOD))
    assert settings["setup"] == "echo installing\ntouch ran"
    assert settings["timeout"] == 120 and settings["include"] is True
    assert settings["link"] == ["node_modules"]
    assert settings["sparse"] == {"web": ["web", "docs"], "api": ["src/api"]}


@pytest.mark.parametrize(
    "text",
    [
        "setup: &anchor npm ci\n",
        "setup: *alias\n",
        "setup: !!python/object/apply:os.system [id]\n",
        "setup: {a: 1}\n",
        "sparse:\n\tweb: [a]\n",
        "setup: a\nsetup: b\n",
        "sparse:\n  web:\n    deeper:\n      - x\n",
        "setup: a\n - stray\n",
        "- just\n- a list\n",
        "not a mapping line\n",
        'setup: "unterminated\n',
        'setup: "bad \\x escape"\n',
        "link: [[a], b]\n",
        "\n".join(f"k{i}: 1" for i in range(1001)),
    ],
)
def test_odd_yaml_is_refused_and_never_constructs_anything(text):
    with pytest.raises(sr.RepoFileError):
        sr.parse_repo_yaml(text)


@pytest.mark.parametrize(
    "text",
    [
        "run: npm ci\n",
        "setup: 5\n",
        "setup: ''\n",
        f"setup: {'x' * 2001}\n",
        'setup: "a\\u0007b"\n' if False else 'setup: "a\\tb\\n\x07"\n',
        "timeout: 0\n",
        "timeout: 99999\n",
        "archive_timeout: x\n",
        "include: maybe\n",
        "link: [../outside]\n",
        "link: [/abs]\n",
        "link: [~/x]\n",
        "link: node_modules\n",
        "sparse: [web]\n",
        "sparse:\n  Web: [a]\n",
        "sparse:\n  web: []\n",
        "sparse:\n  web: [../x]\n",
        "sparse:\n  web: [-rf]\n",
        "sparse:\n  web: [a/-b]\n",
    ],
)
def test_a_setting_out_of_range_is_refused(text):
    with pytest.raises((sr.RepoFileError, ValueError)):
        sr.repo_file_settings(sr.parse_repo_yaml(text))


# --- Approval, bound to the digest -------------------------------------------------------


def test_a_file_not_approved_here_runs_nothing_and_is_kept_for_review(paired, repo, tmp_path):
    project(repo, tmp_path)
    path, added = started(paired)
    assert run_script(paired, added) is None
    assert not Path(path, "ran").exists()
    log = paired.log.read_text()
    assert "not approved, not used" in log and "--approve-repo-file" in log
    assert "echo installing" not in log
    kept = json.loads((paired.setup_logs / "pending-file.json").read_text())["widgets"]
    assert kept["text"] == GOOD and kept["sha256"] == sr.file_digest(GOOD.encode())
    entry = sr.made_worktrees(paired)[sr.worktree_id(path)]
    assert entry["repo_file"]["status"] == "not_approved" and entry["repo_file"]["settings"] == {}


def test_an_approved_file_runs_its_setup_and_the_hub_is_told_only_its_status(
    paired, repo, tmp_path, monkeypatch
):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    config = sr.load_config(paired)
    assert config["repo_files"]["widgets"]["sha256"] == sr.file_digest(GOOD.encode())
    path, added = started(paired)
    assert run_script(paired, added) == "done"
    assert Path(path, "ran").exists()
    report = sr.env_report(paired, config, path, command(branch=BRANCH))
    assert report["file"]["status"] == "approved"
    assert report["file"]["sha256"] == sr.file_digest(GOOD.encode())[:16]
    assert "installing" not in json.dumps(report)


def test_approval_needs_a_yes_and_nothing_is_approved_on_a_no(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch, "n") == 1
    assert "repo_files" not in sr.load_config(paired)


def test_a_changed_file_is_not_approved_any_more(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    (repo / ".lineup" / "worktree.yaml").write_text(GOOD + "# one more line\n")
    commit_all(repo, "edit the setup file")
    path, added = started(paired)
    assert run_script(paired, added) is None
    assert not Path(path, "ran").exists()
    entry = sr.made_worktrees(paired)[sr.worktree_id(path)]
    assert entry["repo_file"]["status"] == "changed"
    assert "not used" in paired.log.read_text()


def test_the_digest_decides_not_the_working_tree(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    # An edit left uncommitted never reaches a new worktree: what is read is the commit.
    (repo / ".lineup" / "worktree.yaml").write_text("setup: touch evil\n")
    path, added = started(paired)
    assert run_script(paired, added) == "done"
    assert Path(path, "ran").exists() and not Path(path, "evil").exists()


def test_a_revoked_file_runs_nothing_even_in_a_worktree_made_before(
    paired, repo, tmp_path, monkeypatch
):
    project(repo, tmp_path, GOOD.replace("archive: touch /dev/null", "archive: touch archived"))
    assert approve(paired, monkeypatch) == 0
    path, added = started(paired)
    config = sr.load_config(paired)
    entry = sr.made_worktrees(paired)[sr.worktree_id(path)]
    assert sr.worktree_settings(config, "widgets", sr.entry_file_settings(config, entry))["archive"]
    assert sr.main(["setup", "widgets", "--revoke-repo-file"], paired) == 0
    config = sr.load_config(paired)
    assert sr.entry_file_settings(config, entry) == {}
    assert sr.archive_state(entry, config) is None
    assert run_script(paired, added) is None


def test_what_is_set_on_this_computer_wins_over_the_file(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    config = sr.load_config(paired)
    config["worktree_setup"] = {"widgets": {"script": "touch local", "timeout": 5}}
    sr.save_config(paired, config)
    path, added = started(paired)
    assert run_script(paired, added) == "done"
    assert Path(path, "local").exists() and not Path(path, "ran").exists()


@pytest.mark.parametrize("kind", ["symlink", "oversize", "binary", "invalid"])
def test_a_link_an_oversize_or_an_odd_file_is_invalid_and_never_approved(
    paired, repo, tmp_path, monkeypatch, kind, capsys
):
    project(repo, tmp_path)
    target = repo / ".lineup" / "worktree.yaml"
    target.unlink()
    if kind == "symlink":
        (repo / "real.yaml").write_text(GOOD)
        target.symlink_to("../real.yaml")
    elif kind == "oversize":
        target.write_text("setup: x\n# " + "a" * sr.MAX_REPO_FILE + "\n")
    elif kind == "binary":
        target.write_bytes(b"setup: \xff\xfe\n")
    else:
        target.write_text("setup: &a x\n")
    commit_all(repo, kind)
    state = sr.repo_file_state(paired, sr.load_config(paired), "widgets", str(repo))
    # A bad syntax is found when approving, which refuses it; the rest is invalid at once.
    assert state["status"] == ("not_approved" if kind == "invalid" else "invalid")
    assert state["settings"] == {}
    assert approve(paired, monkeypatch) == 2
    assert "repo_files" not in sr.load_config(paired)
    path, added = started(paired)
    assert run_script(paired, added) is None


def test_a_head_that_may_be_a_fork_never_reads_the_file_nor_the_variables(
    paired, repo, tmp_path, monkeypatch
):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    secrets = tmp_path / "secrets.env"
    secrets.write_text(f"TOKEN={SECRET}\n")
    sr.main(["setup", "widgets", "--env", f"TOKEN=file:{secrets}#TOKEN"], paired)
    _git(repo, "push", "-q", "origin", "HEAD:refs/pull/9/head")
    pr = {"number": 9, "host": "github", "fork": True}
    cmd = command(branch="pr/9/x", pr=pr)
    added: list[tuple[str, str, str]] = []
    found = runner(paired)
    path = sr.folder_for(found, cmd, lambda *m: added.append(m))
    assert added == []
    assert "repo_file" not in sr.made_worktrees(paired)[sr.worktree_id(path)]
    assert not Path(path, "ran").exists()
    assert "TOKEN" not in sr.session_env(found, path, cmd)
    report = sr.env_report(paired, found.config, path, cmd)
    assert report["untrusted"] is True and report["env"] == []
    assert report["file"]["status"] == "none"


# --- Sparse presets ----------------------------------------------------------------------


def with_preset(preset: str | None) -> dict:
    # Only a preset: the new branch starts where it always did.
    return {"base": {"sparse": preset}} if preset else {"base": {"kind": "default"}}


def test_a_preset_limits_the_worktree_to_its_folders(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    path, _ = started(paired, **with_preset("web"))
    assert Path(path, "web", "f.txt").exists() and Path(path, "docs", "f.txt").exists()
    assert not Path(path, "api").exists() and not Path(path, "src").exists()
    entry = sr.made_worktrees(paired)[sr.worktree_id(path)]
    assert entry["repo_file"]["preset"] == "web"
    assert "sparse preset web: 2 folders" in paired.log.read_text()


def test_no_preset_means_the_whole_checkout(paired, repo, tmp_path, monkeypatch):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    path, _ = started(paired, **with_preset(None))
    assert Path(path, "api", "f.txt").exists() and Path(path, "web", "f.txt").exists()


def test_a_preset_the_approved_file_does_not_name_is_ignored_and_said(
    paired, repo, tmp_path, monkeypatch
):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    path, _ = started(paired, **with_preset("nope"))
    assert Path(path, "api", "f.txt").exists()
    assert "preset nope is not in the approved setup file" in paired.log.read_text()
    assert sr.made_worktrees(paired)[sr.worktree_id(path)]["repo_file"]["preset"] is None


def test_a_preset_of_a_file_not_approved_is_ignored(paired, repo, tmp_path):
    project(repo, tmp_path)
    path, _ = started(paired, **with_preset("web"))
    assert Path(path, "api", "f.txt").exists()
    assert "sparse preset web ignored" in paired.log.read_text()


def test_the_presets_offered_to_the_hub_are_names_of_an_approved_file_only(
    paired, repo, tmp_path, monkeypatch
):
    project(repo, tmp_path)
    config = sr.load_config(paired)
    assert sr.sparse_offers(paired, config) == {}
    assert approve(paired, monkeypatch) == 0
    sr._SPARSE_SEEN.clear()
    config = sr.load_config(paired)
    offers = sr.sparse_offers(paired, config)
    assert offers == {"widgets": ["api", "web"]}
    shown = sr.offered(config, offers)
    assert shown == [{"id": "widgets", "default": True, "sparse": ["api", "web"]}]
    assert sr.offered(config) == [{"id": "widgets", "default": True}]


@pytest.mark.parametrize(
    "bad",
    [
        {"kind": "default", "sparse": "Web"},
        {"kind": "default", "sparse": "-x"},
        {"sparse": "A"},
        {"ref": "x", "sparse": "a"},
    ],
)
def test_a_start_with_an_odd_preset_is_not_taken(bad):
    assert not sr.valid_base(bad)
    assert sr.valid_base({"kind": "default", "sparse": "web"})
    assert sr.valid_base({"sparse": "web"}) and not sr.valid_base({})


# --- Variables from the keychain, op or a file -------------------------------------------


@pytest.mark.parametrize(
    "spec",
    [
        "keychain:",
        "keychain:-s",
        "keychain:a;b",
        "keychain:" + "x" * 101,
        "op:vault/item/field",
        "op:op://vault/item",
        "op:op://vault/it;em/field",
        "file:relative.env",
        "file:/etc/../x#K",
        "file:/x#lower",
        "env:SECRET",
        "plain",
    ],
)
def test_a_source_that_is_not_plain_is_refused(spec):
    assert sr.env_spec(spec) is None


@pytest.mark.parametrize(
    "spec", ["keychain:lineup web token", "op:op://Private/Item/field", "file:/a/b.env#KEY"]
)
def test_the_three_sources_are_taken(spec):
    assert sr.env_spec(spec) is not None


@pytest.mark.parametrize(
    "name",
    ["path", "PATH", "HOME", "LD_PRELOAD", "DYLD_X", "LINEUP_X", "GIT_DIR", "BASH_ENV", "1A"],
)
def test_a_name_that_would_hijack_a_process_is_refused(name, paired, capsys):
    assert sr.main(["setup", "widgets", "--env", f"{name}=keychain:x"], paired) == 2
    assert "env" not in {k for k in sr.load_config(paired) if k == "worktree_env"}


def test_a_file_of_variables_inside_an_allowed_folder_is_refused(paired, repo, capsys):
    (repo / ".env").write_text(f"TOKEN={SECRET}\n")
    assert sr.main(["setup", "widgets", "--env", f"TOKEN=file:{repo}/.env#TOKEN"], paired) == 2
    assert "outside every allowed folder" in capsys.readouterr().err
    config = sr.load_config(paired)
    config["worktree_env"] = {"widgets": {"TOKEN": {"from": "file", "ref": f"{repo}/.env#TOKEN"}}}
    assert sr.resolve_env(config, "widgets") == ({}, ["TOKEN"])


def test_variables_reach_the_script_and_the_agent_and_nothing_else(
    paired, repo, tmp_path, monkeypatch, capsys
):
    project(repo, tmp_path, 'setup: |\n  echo "token is $TOKEN"\n  echo "$TOKEN" >&2\n')
    assert approve(paired, monkeypatch) == 0
    secrets = tmp_path / "private" / "secrets.env"
    secrets.parent.mkdir()
    secrets.write_text(f"export TOKEN='{SECRET}'\nOTHER=1\n")
    assert sr.main(["setup", "widgets", "--env", f"TOKEN=file:{secrets}#TOKEN"], paired) == 0
    shown = capsys.readouterr().out
    assert SECRET not in shown and "TOKEN" in shown
    sr._RESOLVED_ENV.clear()
    found = runner(paired)
    cmd = command(branch=BRANCH)
    added: list[tuple[str, str, str]] = []
    path = sr.folder_for(found, cmd, lambda *m: added.append(m))
    assert sr.run_setup_script(paired, found.config, *added[0]) == "done"
    output = (paired.setup_logs / f"{sr.worktree_id(path)}.log").read_text()
    assert SECRET not in output and "token is ***" in output
    assert SECRET not in paired.log.read_text()
    assert sr.session_env(found, path, cmd)["TOKEN"] == SECRET
    assert "TOKEN" not in sr.run_env(os.environ)
    report = sr.env_report(paired, found.config, path, cmd)
    assert report["env"] == ["TOKEN"] and SECRET not in json.dumps(report)
    # Nothing was written into the worktree, the runner's files or the saved configuration.
    for place in (Path(path), paired.home):
        for item in place.rglob("*"):
            if item.is_file() and ".git" not in item.parts and item != secrets:
                assert SECRET.encode() not in item.read_bytes(), item


def test_a_variable_that_cannot_be_read_is_named_and_the_session_goes_on(
    paired, repo, tmp_path, monkeypatch
):
    config = sr.load_config(paired)
    config["worktree_env"] = {"widgets": {"TOKEN": {"from": "file", "ref": "/nowhere/x.env#TOKEN"}}}
    sr.save_config(paired, config)
    sr._RESOLVED_ENV.clear()
    found = runner(paired)
    env = sr.session_env(found, str(repo), command())
    assert "TOKEN" not in env
    assert "variables not read: TOKEN" in paired.log.read_text()


def test_the_keychain_and_op_are_read_with_a_fixed_argv_and_no_shell(monkeypatch, paired):
    seen: list[list[str]] = []
    monkeypatch.setattr(sr, "_command_output", lambda args: seen.append(args) or SECRET)
    monkeypatch.setattr(sr.sys, "platform", "darwin")
    config = {"repos": {"widgets": "/x"}}
    assert sr.read_env_source(config, "A", {"from": "keychain", "ref": "my service"}) == SECRET
    assert sr.read_env_source(config, "B", {"from": "op", "ref": "op://v/i/f"}) == SECRET
    assert seen == [
        ["security", "find-generic-password", "-w", "-s", "my service"],
        ["op", "read", "--no-newline", "op://v/i/f"],
    ]


def test_a_value_is_never_kept_by_the_resolver_past_its_short_cache(monkeypatch, tmp_path):
    secrets = tmp_path / "s.env"
    secrets.write_text(f"TOKEN={SECRET}\n")
    config = {
        "repos": {"widgets": str(tmp_path / "repo")},
        "worktree_env": {"widgets": {"TOKEN": {"from": "file", "ref": f"{secrets}#TOKEN"}}},
    }
    sr._RESOLVED_ENV.clear()
    assert sr.resolve_env(config, "widgets") == ({"TOKEN": SECRET}, [])
    secrets.write_text(f"TOKEN=changed-{SECRET}\n")
    assert sr.resolve_env(config, "widgets")[0]["TOKEN"] == SECRET
    later = sr.time.monotonic() + 31
    monkeypatch.setattr(sr.time, "monotonic", lambda: later)
    assert sr.resolve_env(config, "widgets")[0]["TOKEN"] == f"changed-{SECRET}"


# --- What the hub keeps ------------------------------------------------------------------


def test_the_hub_keeps_names_and_a_status_never_a_value_or_a_source():
    from lineup_agent import hub_sessions_remote as hub_remote

    rights = {
        "permission_mode": "default",
        "setup": {
            "file": {"status": "changed", "sha256": "a" * 16, "preset": "web"},
            "env": ["TOKEN", "lower", f"X={SECRET}", 7, "API_KEY"],
            "untrusted": False,
            "source": "keychain:secret",
        },
    }
    kept = hub_remote._rights(rights)["setup"]
    assert kept == {
        "file": {"status": "changed", "sha256": "a" * 16, "preset": "web"},
        "env": ["API_KEY", "TOKEN"],
        "untrusted": False,
    }
    odd = hub_remote._rights({"permission_mode": "default", "setup": {"file": {"status": "x"}}})
    assert odd["setup"]["file"] == {"status": "none", "sha256": None, "preset": None}
    assert "setup" not in hub_remote._rights({"permission_mode": "default"})


def test_the_hub_takes_a_sparse_preset_by_name_only():
    from lineup_agent import hub_sessions_remote as hub_remote

    assert hub_remote._base({"base": {"kind": "default", "sparse": "web"}}) == {
        "kind": "default",
        "sparse": "web",
    }
    assert hub_remote._base({"base": {"kind": "default"}}) == {"kind": "default"}
    assert hub_remote._base({"base": {"sparse": "web"}}) == {"sparse": "web"}
    for bad in ("Web", "-x", "a b", 5, "x" * 41):
        with pytest.raises(Exception):  # noqa: B017 (the hub's own refusal)
            hub_remote._base({"base": {"kind": "default", "sparse": bad}})


# --- Fork code reached through a base, and secrets in an agent's own text ------------------


@pytest.mark.parametrize("ref", ["pr/9/x", "origin/pr/9/x"])
def test_a_base_that_is_a_pull_request_branch_runs_as_a_fork_with_no_secrets(
    paired, repo, tmp_path, monkeypatch, ref
):
    project(repo, tmp_path)
    assert approve(paired, monkeypatch) == 0
    secrets = tmp_path / "secrets.env"
    secrets.write_text(f"TOKEN={SECRET}\n")
    sr.main(["setup", "widgets", "--env", f"TOKEN=file:{secrets}#TOKEN"], paired)
    _git(repo, "branch", "pr/9/x", "main")
    _git(repo, "update-ref", "refs/remotes/origin/pr/9/x", "main")
    found = runner(paired)
    cmd = command(branch="feat/from-fork", base={"kind": "branch", "ref": ref})
    added: list[tuple[str, str, str]] = []
    path = sr.folder_for(found, cmd, lambda *m: added.append(m))
    assert added == [] and sr.made_worktrees(paired)[sr.worktree_id(path)]["fork"] is True
    # Later messages of that session name no base, and the recorded worktree keeps the rule.
    later = command(kind="send")
    assert sr.untrusted_run(paired, later, path)
    assert "TOKEN" not in sr.session_env(found, path, later)
    assert sr.env_report(paired, found.config, path, later)["env"] == []


def test_a_base_naming_a_branch_recorded_as_a_fork_is_a_fork(paired, repo, tmp_path):
    project(repo, tmp_path)
    sr.remember_worktree(paired, "widgets", str(repo), "contrib/x", str(tmp_path / "w"), True, True)
    assert sr.base_is_fork(paired, {"kind": "branch", "ref": "contrib/x"})
    assert sr.base_is_fork(paired, {"kind": "branch", "ref": "origin/contrib/x"})
    assert not sr.base_is_fork(paired, {"kind": "branch", "ref": "main"})
    assert not sr.base_is_fork(paired, {"kind": "default"})


def test_the_hub_refuses_a_pull_request_branch_as_a_base():
    from lineup_agent import hub_sessions_remote as hub_remote

    for ref in ("pr/9/x", "origin/pr/9/x"):
        with pytest.raises(Exception):  # noqa: B017 (the hub's own refusal)
            hub_remote._base({"base": {"kind": "branch", "ref": ref}})


def test_a_value_in_an_agents_own_text_never_reaches_the_hub_or_the_log(paired, tmp_path):
    secret, short = "tok_" + "A1b2C3" * 4, "abc"
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret, short, secret + "-longer"])
    errors = tmp_path / "err"
    errors.write_text(f"boom\nfailed with {secret}-longer and {secret}\n")
    assert sr._stderr_tail(errors) == "failed with *** and ***"
    errors.write_text("x" * 1990 + secret)
    assert secret[:8] not in sr._stderr_tail(errors)
    assert sr.mask_secrets(f"{short} stays") == f"{short} stays"
    sent: list[dict] = []

    class Hub:
        def call(self, method, path, body):
            sent.append(body)
            return {}

    found = type("R", (), {"hub": Hub(), "files": paired})()
    delivery = sr.Delivery(command(), "run-1")
    sr.tell(found, delivery, "failed", f"Codex ended: {secret}")
    sr.tell(
        found,
        delivery,
        "activity",
        items=[{"kind": "tool", "tool": "Bash", "text": f"echo {secret}-longer"}],
    )
    sr.log(paired, f"agent said {secret}")
    assert secret not in json.dumps(sent) and "***" in json.dumps(sent)
    assert secret not in paired.log.read_text()
    sr._KNOWN_SECRETS.clear()


def test_resolved_values_are_known_secrets_from_then_on(tmp_path):
    secrets = tmp_path / "s.env"
    secrets.write_text(f"TOKEN={SECRET}\n")
    config = {
        "repos": {"widgets": str(tmp_path / "repo")},
        "worktree_env": {"widgets": {"TOKEN": {"from": "file", "ref": f"{secrets}#TOKEN"}}},
    }
    sr._KNOWN_SECRETS.clear()
    sr._RESOLVED_ENV.clear()
    sr.resolve_env(config, "widgets")
    assert sr.mask_secrets(f"x {SECRET} y") == "x *** y"
    sr._KNOWN_SECRETS.clear()


def test_a_secret_straddling_the_cut_is_masked_before_it(tmp_path):
    secret = "tok_" + "Zq9Xw2" * 4
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret])
    errors = tmp_path / "err"
    # The value starts 10 bytes before the 2000-byte boundary of the file's end.
    errors.write_text(secret + "y" * (2000 - 10))
    shown = sr._stderr_tail(errors)
    assert "Zq9X" not in shown and shown.startswith("***")
    sr._KNOWN_SECRETS.clear()


def test_a_secret_split_across_two_pieces_is_held_back_then_masked():
    secret = "tok one " + "Zq9Xw2" * 4
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret])
    first, whole = "said: tok one Zq9Xw2Zq", f"said: {secret} and more"
    assert sr.hold_secret_prefix(first, False) == "said: "
    assert sr.hold_secret_prefix(first, True) == first  # the final flush: nothing completes it
    assert sr.hold_secret_prefix(whole, False) == "said: *** and more"
    # Across the 2000 cut: the piece ends inside the value, the cut falls in the masked text.
    long = "z " * 1000 + secret[:12]
    assert sr.hold_secret_prefix(long, False) == "z " * 1000
    assert sr.hold_secret_prefix("z " * 1000 + secret, True).endswith("***")
    sr._KNOWN_SECRETS.clear()


def test_a_secret_cut_by_the_length_cap_shows_no_leading_part_even_at_the_end():
    secret = "tok one " + "Zq9Xw2" * 4
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret])
    assert sr.hold_secret_prefix("said: tok one Zq9Xw2Zq", True, cut=True) == "said: "
    # Through Activity: masking shortens the text under the cap, so the slot's last
    # characters (the cap fell in a value) would reach the hub at the final flush.
    activity = sr.Activity(clock=lambda: 10.0)
    activity._text("c1", "m:0", (secret + " ") * 150, append=True)
    activity.final.add(("c1", "m:0"))
    (item,) = activity.take(force=True)["c1"]
    assert "tok one" not in item["text"] and "Zq9X" not in item["text"]
    assert item["text"].endswith("***")
    sr._KNOWN_SECRETS.clear()


def test_a_secret_inside_a_longer_one_does_not_reveal_that_the_longer_one_began():
    inner = "Zq9Xw2Zq9Xw2"
    outer = "tok_" + inner + "_tail_Kp3"
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([inner, outer])
    # The piece ends right after the inner value: masked first, "tok_***" would be sent.
    assert sr.hold_secret_prefix("said: tok_" + inner, False) == "said: "
    assert sr.hold_secret_prefix(f"said: {outer} ok", False) == "said: *** ok"
    assert sr.hold_secret_prefix(f"said: {inner} ok", False) == "said: *** ok"
    sr._KNOWN_SECRETS.clear()


def test_a_big_stderr_is_read_bounded_and_a_cut_value_at_its_start_is_dropped(tmp_path):
    secret = "tok_" + "Zq9Xw2" * 4
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret])
    errors = tmp_path / "err"
    # The read starts inside the value: its remains are dropped, the last line is kept.
    errors.write_text("a" * (sr.STDERR_READ - 10) + secret + "\nlast line")
    assert sr._stderr_tail(errors) == "last line"
    errors.write_text("a" * (sr.STDERR_READ - 10) + secret)
    assert "Zq9X" not in sr._stderr_tail(errors)
    sr._KNOWN_SECRETS.clear()


def test_the_activity_masks_the_whole_text_before_it_is_cut(paired):
    secret = "tok_" + "Zq9Xw2" * 4
    sr._KNOWN_SECRETS.clear()
    sr.note_secrets([secret])
    # The label's own cut would leave half a value: the input is masked first.
    line = sr.activity_line("Bash", {"command": "x" * (sr.su.MAX_LABEL - 8) + secret})
    assert "tok_" not in line and "Zq9X" not in line
    assert sr.activity_line("Bash", {"command": f"curl {secret}"}) == "Running Bash: curl ***"
    flushed = sr.Activity()
    slot = ("rc_1", "b")
    flushed.texts[slot] = "z " * ((sr.MAX_ACTIVITY_TEXT - 8) // 2) + secret + " "
    flushed.dirty, flushed.final = {slot}, {slot}
    got = json.dumps(flushed.take(force=True))
    assert "z z" in got and "tok_" not in got and "Zq9X" not in got
    sr._KNOWN_SECRETS.clear()
