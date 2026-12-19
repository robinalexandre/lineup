"""Several accounts per agent on a computer (clients/session_upload, runner 1.23, docs/hub-api.md
§8.27): declared on the computer, each its own config home, switched for the next runs only, and
a session continued with the account that holds it. Only temporary config homes and stand-in
programs: no real agent runs and no real home is read."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import NEW, SESSION, command, runner, sr, su

paired, hub, files, repo, fake_claude = (
    base.paired,
    base.hub,
    base.files,
    base.repo,
    base.fake_claude,
)

KEPT = "do-not-touch"
UUID_B = "1b2c3d4e-5f6a-4b7c-8d9e-1f2a3b4c5d6e"


@pytest.fixture(autouse=True)
def clean_environment(monkeypatch):
    for name in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "FAKE_CLAUDE_LIMIT"):
        monkeypatch.delenv(name, raising=False)


@pytest.fixture
def stand_in(tmp_path, monkeypatch):
    """Claude Code's stream-json mode as the runner's own tests fake it, recording the config home
    it was given, keeping its transcript there and reporting a limit when told to."""
    text = base.FAKE_CLAUDE.replace("SECRET_HERE", base.SECRET)
    text = text.replace(
        'record = {"argv": argv,',
        'record = {"config": os.environ.get("CLAUDE_CONFIG_DIR"), "argv": argv,',
    )
    text = text.replace(
        'projects = os.environ.get("FAKE_CLAUDE_PROJECTS")',
        'projects = os.environ.get("FAKE_CLAUDE_PROJECTS") or (\n'
        '    os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "projects")\n'
        '    if os.environ.get("CLAUDE_CONFIG_DIR") else None)',
    )
    text = text.replace(
        '    out({"type": "result", "subtype": "success", "is_error": False})',
        '    if os.environ.get("FAKE_CLAUDE_LIMIT"):\n'
        '        out({"type": "rate_limit_event", "rate_limit_info": {"status": "rejected",\n'
        '             "rateLimitType": "five_hour", "utilization": 1.0,\n'
        '             "resetsAt": float(os.environ["FAKE_CLAUDE_LIMIT"])}})\n'
        '    out({"type": "result", "subtype": "success", "is_error": False})',
    )
    assert text.count("FAKE_CLAUDE_LIMIT") == 2 and text.count('"config"') == 1
    script = tmp_path / "bin" / "claude"
    script.parent.mkdir()
    script.write_text(f"#!{sys.executable}\n" + text, encoding="utf-8")
    script.chmod(0o755)
    record = tmp_path / "record.json"
    monkeypatch.setenv("FAKE_CLAUDE_RECORD", str(record))
    for name in ("FAKE_CLAUDE_PAUSE", "FAKE_CLAUDE_PROJECTS", "FAKE_CLAUDE_MODE"):
        monkeypatch.delenv(name, raising=False)
    return script, record


@pytest.fixture(autouse=True)
def no_report(monkeypatch):
    """The unasked report to the hub goes nowhere (its own tests cover the hub's side)."""
    told: list[dict] = []
    monkeypatch.setattr(
        sr, "report_accounts", lambda found: told.append(sr.accounts_view(found, False))
    )
    return told


def add(paired, tmp_path, name="work", agent="claude", **flags):
    (tmp_path / "accounts").mkdir(exist_ok=True)
    home = tmp_path / "accounts" / name
    argv = ["accounts", "add", agent, "--label", name.title(), "--home", str(home)]
    for key, value in flags.items():
        argv += [f"--{key}", value]
    assert sr.main(argv, paired) == 0
    return home


def accounts_file(paired) -> dict:
    return json.loads(paired.paths.accounts_file.read_text())


# --- Declaring accounts: on the computer only ---------------------------------------------


def test_an_account_is_added_with_its_own_home_and_says_how_to_sign_in(paired, tmp_path, capsys):
    home = add(paired, tmp_path)
    shown = capsys.readouterr().out
    assert "CLAUDE_CONFIG_DIR=" in shown and "claude auth login" in shown
    assert home.is_dir() and stat.S_IMODE(home.stat().st_mode) & 0o077 == 0
    (declared,) = accounts_file(paired)["accounts"]["claude"]
    assert declared == {"id": "work", "label": "Work", "home": os.path.realpath(home)}
    assert [a.id for a in paired.paths.accounts("claude")] == ["default", "work"]
    assert paired.paths.active_account("claude") == "default"


def test_codex_accounts_name_codex_home(paired, tmp_path, capsys):
    add(paired, tmp_path, "alt", "codex")
    shown = capsys.readouterr().out
    assert "CODEX_HOME=" in shown and "codex login" in shown


@pytest.mark.parametrize(
    "case",
    [
        "inside_own_home",
        "own_home",
        "holds_runner",
        "relative",
        "file",
        "dup_label",
        "bad_id",
        "no_parent",
    ],
)
def test_a_wrong_account_is_refused_in_words_and_changes_nothing(paired, tmp_path, capsys, case):
    own = paired.paths.claude
    (tmp_path / "afile").write_text("x")
    add(paired, tmp_path, "work")
    capsys.readouterr()
    argv = {
        "inside_own_home": ["--label", "A", "--home", str(own / "other")],
        "own_home": ["--label", "A", "--home", str(own)],
        "holds_runner": ["--label", "A", "--home", str(own.parent)],
        "relative": ["--label", "A", "--home", "relative/path"],
        "file": ["--label", "A", "--home", str(tmp_path / "afile")],
        "dup_label": ["--label", "work", "--home", str(tmp_path / "accounts" / "second")],
        "bad_id": ["--label", "A", "--home", str(tmp_path / "x"), "--id", "Bad Id!"],
        "no_parent": ["--label", "A", "--home", str(tmp_path / "nowhere" / "x")],
    }[case]
    before = paired.paths.accounts_file.read_text()
    assert sr.main(["accounts", "add", "claude", *argv], paired) == 2
    assert "Refused" in capsys.readouterr().err
    assert paired.paths.accounts_file.read_text() == before


def test_at_most_eight_accounts_per_agent(paired, tmp_path):
    for index in range(su.MAX_ACCOUNTS):
        add(paired, tmp_path, f"a{index}")
    home = tmp_path / "accounts" / "ninth"
    assert sr.main(["accounts", "add", "claude", "--label", "9", "--home", str(home)], paired) == 2


def test_the_same_label_for_another_agent_is_fine_and_ids_stay_unique(paired, tmp_path):
    add(paired, tmp_path, "work", "claude")
    add(paired, tmp_path, "work2", "codex", id="work")
    assert accounts_file(paired)["accounts"]["codex"][0]["id"] == "work"


def test_removing_an_account_only_forgets_it(paired, tmp_path, capsys):
    home = add(paired, tmp_path)
    (home / ".credentials.json").write_text(KEPT)
    sr.main(["accounts", "use", "claude", "work"], paired)
    assert sr.main(["accounts", "remove", "claude", "work"], paired) == 0
    assert (home / ".credentials.json").read_text() == KEPT
    assert paired.paths.active_account("claude") == "default"
    assert accounts_file(paired)["accounts"]["claude"] == []
    assert sr.main(["accounts", "remove", "claude", "work"], paired) == 2


def test_the_runner_never_reads_or_writes_credentials_when_declaring(paired, tmp_path):
    home = tmp_path / "accounts" / "work"
    home.mkdir(parents=True)
    secret = home / ".credentials.json"
    secret.write_text(KEPT)
    before = secret.stat().st_mtime_ns
    add(paired, tmp_path)
    sr.main(["accounts", "use", "claude", "work"], paired)
    sr.main(["accounts", "remove", "claude", "work"], paired)
    assert secret.read_text() == KEPT and secret.stat().st_mtime_ns == before
    assert sorted(p.name for p in home.iterdir()) == [".credentials.json"]


def test_the_automatic_switch_is_off_until_it_is_turned_on_here(paired, capsys):
    assert su.read_accounts(paired.paths)["auto"] is False
    sr.main(["accounts", "auto"], paired)
    assert "off" in capsys.readouterr().out
    sr.main(["accounts", "auto", "on"], paired)
    assert su.read_accounts(paired.paths)["auto"] is True
    sr.main(["accounts", "auto", "off"], paired)
    assert su.read_accounts(paired.paths)["auto"] is False


def test_a_hand_written_file_is_read_only_as_far_as_it_is_well_formed(paired):
    paired.home.mkdir(parents=True, exist_ok=True)
    paired.paths.accounts_file.write_text(
        json.dumps(
            {
                "auto": "yes",
                "active": {"claude": "ghost", "evil": "x"},
                "accounts": {
                    "claude": [
                        {"id": "ok", "label": "Ok", "home": "/abs/ok"},
                        {"id": "default", "label": "no", "home": "/abs/d"},
                        {"id": "rel", "label": "no", "home": "relative"},
                        {"id": "../x", "label": "no", "home": "/abs/x"},
                        {"id": "ok", "label": "again", "home": "/abs/ok2"},
                        "nope",
                    ]
                },
            }
        )
    )
    state = su.read_accounts(paired.paths)
    assert state["auto"] is False
    assert [a["id"] for a in state["accounts"]["claude"]] == ["ok"]
    # An active account nobody declared falls back to the computer's own.
    assert paired.paths.active_account("claude") == "default"


# --- A computer with one account is as it was ----------------------------------------------


def test_one_account_runs_in_the_environment_it_always_had(paired, hub, stand_in):
    script, record = stand_in
    found = start_and_wait(paired, hub, script, command())
    assert json.loads(record.read_text())["config"] is None
    assert [e["event"] for e in hub.events][-1] == "done"
    assert not paired.paths.accounts_file.exists()
    assert not (paired.home / "session-accounts.json").exists()
    assert sr.account_vars(found.paths.account("claude", None)) == {}


def test_the_poll_and_the_scan_say_nothing_new_without_accounts(paired):
    view = sr.accounts_view(runner(paired), probe=False)
    assert view["auto"] is False and view["events"] == []
    (agent,) = view["agents"]
    assert [a["id"] for a in agent["accounts"]] == ["default"]


# --- Runs: the account is fixed at the start -----------------------------------------------


def start_and_wait(paired, hub, script, item):
    hub.offer(item)
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    return found


def test_a_new_run_uses_the_active_accounts_home_and_keeps_its_transcript_there(
    paired, hub, repo, stand_in, tmp_path
):
    script, record = stand_in
    home = add(paired, tmp_path)
    sr.main(["accounts", "use", "claude", "work"], paired)
    start_and_wait(paired, hub, script, command())
    done = json.loads(record.read_text())
    assert done["config"] == os.path.realpath(home)
    assert list((home / "projects").glob(f"*/{NEW}.jsonl"))
    assert not list(paired.paths.projects.glob("*/*.jsonl"))
    assert paired.paths.account_of_transcript(NEW) == "work"
    assert sr.session_accounts(paired)[NEW] == {"agent": "claude", "account": "work"}
    assert [e["event"] for e in hub.events][-1] == "done"


def test_a_switch_never_moves_a_session_that_a_home_holds(paired, hub, repo, stand_in, tmp_path):
    script, record = stand_in
    home = add(paired, tmp_path)
    sr.main(["accounts", "use", "claude", "work"], paired)
    start_and_wait(paired, hub, script, command())
    # The user switches back; the session still continues with the account that holds it.
    sr.main(["accounts", "use", "claude", "default"], paired)
    record.unlink()
    hub.events.clear()
    start_and_wait(
        paired, hub, script, command("send", session_id=NEW, message_uuid=base.UUID_A, attempt=1)
    )
    assert json.loads(record.read_text())["config"] == os.path.realpath(home)
    assert "--resume" in json.loads(record.read_text())["argv"]
    # A new session goes with the account active now: the computer's own.
    record.unlink()
    other = "9c1e0d2f-2222-4000-8000-000000000003"
    start_and_wait(paired, hub, script, command(session_id=other, id="rc_00000000000000a2"))
    assert json.loads(record.read_text())["config"] is None


def test_a_session_of_a_forgotten_account_is_refused_in_words_never_started_again(
    paired, hub, repo, stand_in, tmp_path
):
    script, record = stand_in
    home = add(paired, tmp_path)
    sr.main(["accounts", "use", "claude", "work"], paired)
    start_and_wait(paired, hub, script, command())
    transcript = next((home / "projects").glob(f"*/{NEW}.jsonl"))
    before = transcript.read_text()
    sr.main(["accounts", "remove", "claude", "work"], paired)
    record.unlink()
    hub.events.clear()
    start_and_wait(
        paired, hub, script, command("send", session_id=NEW, message_uuid=UUID_B, attempt=1)
    )
    assert not record.exists(), "no agent ran: its history would have started over"
    last = hub.events[-1]
    assert last["event"] == "failed" and "forgotten" in last["detail"]
    assert "accounts add" in last["detail"] and str(home) not in last["detail"]
    assert transcript.read_text() == before


def test_a_terminal_session_in_an_account_home_is_found_and_continued_there(
    paired, hub, repo, stand_in, tmp_path
):
    script, record = stand_in
    home = add(paired, tmp_path)
    folder = home / "projects" / "-dev-widgets"
    folder.mkdir(parents=True)
    (folder / f"{SESSION}.jsonl").write_text(json.dumps({"type": "user", "cwd": str(repo)}) + "\n")
    start_and_wait(paired, hub, script, command("send", message_uuid=base.UUID_A, attempt=1))
    assert json.loads(record.read_text())["config"] == os.path.realpath(home)


def test_an_account_the_session_never_ran_with_does_not_refuse_it(paired):
    found = runner(paired)
    account, refusal = sr.run_account(found, "claude", NEW)
    assert refusal is None and account.id == "default"


# --- The environment of a run ---------------------------------------------------------------


def test_the_account_home_is_set_last_and_only_for_a_declared_account(paired, tmp_path, repo):
    home = add(paired, tmp_path, "work")
    found = runner(paired)
    work = found.paths.account("claude", "work")
    assert sr.account_vars(work) == {"CLAUDE_CONFIG_DIR": os.path.realpath(home)}
    env = sr.session_env(found, str(repo), command(), sr.account_vars(work))
    assert env["CLAUDE_CONFIG_DIR"] == os.path.realpath(home) and env["LINEUP_RUNNER"] == "1"
    own = sr.session_env(
        found, str(repo), command(), sr.account_vars(found.paths.account("claude", "default"))
    )
    assert "CLAUDE_CONFIG_DIR" not in own


def test_codex_gets_codex_home(paired, tmp_path):
    paired.paths.codex = tmp_path / ".codex"
    home = add(paired, tmp_path, "alt", "codex")
    alt = runner(paired).paths.account("codex", "alt")
    assert sr.account_vars(alt) == {"CODEX_HOME": os.path.realpath(home)}


# --- What the hub is told and may ask -------------------------------------------------------


@pytest.fixture
def probes(monkeypatch):
    seen: list[tuple[list[str], dict | None]] = []

    def fake(argv, seconds, extra_env=None):
        seen.append((argv, extra_env))
        signed = extra_env is None or "work" in extra_env.get("CLAUDE_CONFIG_DIR", "")
        return 0, json.dumps({"loggedIn": signed, "email": "me@example.com"})

    monkeypatch.setattr(sr, "cli_exec", fake)
    monkeypatch.setattr(sr, "installed", lambda program: True)
    return seen


def test_a_scan_says_ids_labels_and_signed_in_never_a_path_or_an_email(paired, tmp_path, probes):
    home = add(paired, tmp_path, "work")
    done = sr.answer_account(runner(paired), {"id": "ac_0000000000000001", "kind": "scan"})
    text = json.dumps(done)
    assert str(home) not in text and "me@example.com" not in text and "accounts" in text
    (agent,) = done["accounts"]["agents"]
    assert [(a["id"], a["label"], a["active"], a["signed_in"]) for a in agent["accounts"]] == [
        ("default", None, True, True),
        ("work", "Work", False, True),
    ]
    # Each probe is the agent's own status command, the account's home in its environment.
    env = [extra for argv, extra in probes if extra]
    assert env == [{"CLAUDE_CONFIG_DIR": os.path.realpath(home)}]
    assert all(argv[1:] == ["auth", "status"] for argv, _ in probes)


def test_a_switch_names_an_id_the_runner_declared_and_checks_it_again(paired, tmp_path):
    add(paired, tmp_path, "work")
    found = runner(paired)
    ask = lambda target: sr.answer_account(  # noqa: E731
        found, {"id": "ac_0000000000000001", "kind": "switch", "target": target}
    )
    assert ask("claude:ghost") == {"result": "refused", "code": "not_found"}
    assert ask("claude:../../etc")["result"] == "failed"
    assert ask("evil:work")["result"] == "failed"
    assert ask(None)["result"] == "failed"
    assert paired.paths.active_account("claude") == "default"
    done = ask("claude:work")
    assert done["result"] == "done"
    assert [a["active"] for a in done["accounts"]["agents"][0]["accounts"]] == [False, True]
    assert ask("claude:default")["result"] == "done"
    assert paired.paths.active_account("claude") == "default"


def test_a_switch_does_not_touch_a_running_session(paired, tmp_path, hub, stand_in, monkeypatch):
    script, record = stand_in
    add(paired, tmp_path, "work")
    monkeypatch.setenv("FAKE_CLAUDE_PAUSE", "1.5")
    hub.offer(command())
    found = runner(paired, script)
    found.step(0)
    deadline = time.time() + 20
    while not record.exists() and time.time() < deadline:
        time.sleep(0.05)
    assert record.exists()
    (live,) = found.lives.values()
    assert live.thread.is_alive()
    done = sr.switch_account(found, "claude:work")
    assert done["result"] == "done" and paired.paths.active_account("claude") == "work"
    found.join(60)
    assert live.account.id == "default", "a process keeps the account it started with"
    assert json.loads(record.read_text())["config"] is None
    assert [e["event"] for e in hub.events][-1] == "done"


def test_the_request_kinds_are_the_known_ones_and_the_id_a_fixed_shape():
    assert sr.ACCOUNT_KINDS == ("scan", "switch")
    assert sr.ACCOUNT_REQUEST_ID.fullmatch("ac_0123456789abcdef")
    assert not sr.ACCOUNT_REQUEST_ID.fullmatch("ac_../etc")


# --- The automatic switch ------------------------------------------------------------------


def limited(found, agent="claude", account=None, reset=None):
    return sr.note_agent_limit(found, agent, account, reset or time.time() + 3600)


def test_nothing_switches_while_the_computers_switch_is_off(paired, tmp_path):
    add(paired, tmp_path, "work")
    assert limited(runner(paired)) is False
    assert paired.paths.active_account("claude") == "default"
    assert su.read_accounts(paired.paths)["events"] == []


def test_the_next_account_takes_over_for_the_next_runs_and_the_app_is_told(
    paired, tmp_path, no_report
):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    reset = time.time() + 3600
    assert limited(runner(paired), reset=reset) is True
    assert paired.paths.active_account("claude") == "work"
    (event,) = su.read_accounts(paired.paths)["events"]
    assert (event["kind"], event["from"], event["to"]) == ("auto_switch", "default", "work")
    time.sleep(0.3)
    shown = sr.accounts_view(runner(paired), probe=False)["events"]
    assert shown[0]["kind"] == "auto_switch" and shown[0]["resets_at"].endswith("Z")
    assert "/" not in json.dumps(shown[0]["from"])
    assert no_report, "the hub hears of it without asking"


def test_one_account_is_never_left_twice_for_the_same_limit(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    assert limited(found, reset=time.time() + 3600) is True
    # Back on the first (the user's own choice), its limit still holds: no second move.
    sr.main(["accounts", "use", "claude", "default"], paired)
    assert limited(found, reset=time.time() + 3600) is False
    assert paired.paths.active_account("claude") == "default"
    assert len(su.read_accounts(paired.paths)["events"]) == 1


def test_it_never_loops_between_two_accounts_that_are_both_limited(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    assert limited(found) is True
    # The second reports its limit too: the first is still held, so there is nowhere to go.
    assert limited(found) is False
    assert paired.paths.active_account("claude") == "work"
    kinds = [e["kind"] for e in su.read_accounts(paired.paths)["events"]]
    assert kinds == ["auto_switch", "no_account"]
    assert limited(found) is False and len(su.read_accounts(paired.paths)["events"]) == 2


def test_after_the_limit_resets_the_account_can_be_left_again(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    assert limited(found, reset=time.time() + 3600) is True
    state = su.read_accounts(paired.paths)
    state["limited"]["claude:default"] = time.time() - 10
    sr.write_accounts(paired, state)
    # The second reports its own limit: the first is free again and takes over.
    assert limited(found, account="work") is True
    assert paired.paths.active_account("claude") == "default"


def test_a_session_kept_on_another_account_moves_nothing(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    # The next runs use the computer's own account; a continued session on "work" hit its limit.
    assert limited(found, account="work") is False
    assert paired.paths.active_account("claude") == "default"
    assert su.read_accounts(paired.paths)["events"] == []


def test_a_limit_without_a_reset_holds_for_a_while(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    assert sr.note_agent_limit(found, "claude", None, None) is True
    held = su.read_accounts(paired.paths)["limited"]["claude:default"]
    assert time.time() < held <= time.time() + sr.LIMIT_HOLD + 5


def test_three_accounts_go_round_skipping_the_held_ones(paired, tmp_path):
    add(paired, tmp_path, "one")
    add(paired, tmp_path, "two")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    state = su.read_accounts(paired.paths)
    state["limited"]["claude:one"] = time.time() + 3000
    sr.write_accounts(paired, state)
    assert limited(found) is True
    assert paired.paths.active_account("claude") == "two"


def test_a_run_that_hears_the_agent_report_its_limit_switches_for_the_next_run(
    paired, hub, repo, stand_in, tmp_path, monkeypatch
):
    script, record = stand_in
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    monkeypatch.setenv("FAKE_CLAUDE_LIMIT", str(time.time() + 3600))
    start_and_wait(paired, hub, script, command())
    # The run itself ended normally, under the account it started with.
    assert [e["event"] for e in hub.events][-1] == "done"
    assert json.loads(record.read_text())["config"] is None
    assert paired.paths.active_account("claude") == "work"
    state = su.read_accounts(paired.paths)
    assert state["limited"]["claude:default"] > time.time()
    # The window it named is kept for the account that ran.
    assert su.read_limits(paired.paths, account="default")["five_hour"]["used_percentage"] == 100
    assert su.read_limits(paired.paths, account="work") is None


def test_a_warning_is_not_a_limit(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    event = {
        "type": "rate_limit_event",
        "rate_limit_info": {
            "status": "allowed_warning",
            "rateLimitType": "five_hour",
            "utilization": 0.95,
            "resetsAt": time.time() + 3600,
        },
    }
    live = sr.Live.__new__(sr.Live)
    live.runner = runner(paired)
    live.account = None
    assert su.note_rate_limit(paired.paths, event, account=None) is True
    assert paired.paths.active_account("claude") == "default"
    assert su.read_accounts(paired.paths)["limited"] == {}


def test_codex_reports_its_limit_in_words(paired, tmp_path):
    paired.paths.codex = tmp_path / ".codex"
    add(paired, tmp_path, "alt", "codex")
    sr.main(["accounts", "auto", "on"], paired)
    assert sr._CODEX_LIMIT_TEXT.search("You've hit your usage limit. Try again later.")
    assert not sr._CODEX_LIMIT_TEXT.search("rate limit exceeded, retry")
    found = runner(paired)
    run = sr.CodexRun.__new__(sr.CodexRun)
    run.runner, run.account = found, found.paths.account("codex", None)
    run._limit_reported()
    assert paired.paths.active_account("codex") == "alt"


# --- Everything that reads a config home reads them all -----------------------------------


def transcript(root: Path, session: str, folder="-dev-widgets") -> Path:
    path = root / "projects" / folder / f"{session}.jsonl"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"type": "user", "cwd": "/x"}) + "\n")
    return path


def test_the_uploader_finds_the_transcripts_of_every_home(paired, tmp_path):
    home = add(paired, tmp_path)
    transcript(paired.paths.claude, SESSION)
    transcript(home, NEW)
    found = {s.session_id: s.account for s in su.discover_all(paired.paths)}
    assert found == {SESSION: "default", NEW: "work"}
    assert len(paired.paths.project_glob(f"*/{NEW}.jsonl")) == 1
    assert sr.has_transcript(paired.paths, NEW) and sr.has_transcript(paired.paths, SESSION)
    assert sr.session_cwd(paired.paths, NEW) == "/x"
    assert sr.latest_cwd(paired.paths, NEW) == "/x"


def test_a_transcript_in_both_homes_is_the_computers_own(paired, tmp_path):
    home = add(paired, tmp_path)
    transcript(paired.paths.claude, SESSION)
    transcript(home, SESSION)
    (found,) = su.discover_all(paired.paths)
    assert found.account == "default"


def test_a_home_out_of_reach_prunes_nothing(paired, tmp_path):
    home = add(paired, tmp_path)
    source = su.discover_all(paired.paths)
    streams = {"-dev-widgets/x.jsonl": {"line": 1}, "codex/y.jsonl": {"line": 1}}
    su._prune(streams, source, paired.paths.project_roots())
    assert "-dev-widgets/x.jsonl" in streams
    (home / "projects").mkdir(exist_ok=True)
    paired.paths.projects.mkdir(exist_ok=True)
    su._prune(streams, source, paired.paths.project_roots())
    assert "-dev-widgets/x.jsonl" not in streams and "codex/y.jsonl" in streams
    # One home missing again: the others' records are kept.
    streams["-dev-widgets/z.jsonl"] = {"line": 1}
    (home / "projects").rmdir()
    su._prune(streams, source, paired.paths.project_roots())
    assert "-dev-widgets/z.jsonl" in streams


def test_the_sessions_open_now_are_read_from_every_registry(paired, tmp_path):
    home = add(paired, tmp_path)
    for root, session in ((paired.paths.claude, SESSION), (home, NEW)):
        (root / "sessions").mkdir(parents=True, exist_ok=True)
        (root / "sessions" / "1.json").write_text(
            json.dumps({"sessionId": session, "pid": os.getpid()})
        )
    assert su.open_sessions(paired.paths) == sorted([SESSION, NEW])
    assert sr.open_in_a_terminal(paired.paths, NEW, set())
    assert sr.open_in_a_terminal(paired.paths, NEW, {os.getpid()}) is False


def test_a_rename_is_written_where_the_transcript_is(paired, tmp_path):
    home = add(paired, tmp_path)
    path = transcript(home, NEW)
    done = sr.write_titles(paired.paths, [{"session_id": NEW, "title": "Renamed"}], set())
    assert done == {NEW: "Renamed"} and "custom-title" in path.read_text()


def test_the_gauges_of_each_account_stay_apart(paired, tmp_path):
    add(paired, tmp_path)
    now = time.time()
    event = {
        "rate_limit_info": {
            "rateLimitType": "five_hour",
            "utilization": 0.4,
            "resetsAt": now + 3600,
        }
    }
    assert su.note_rate_limit(paired.paths, event, account="work")
    assert su.read_limits(paired.paths, account="work")["five_hour"]["used_percentage"] == 40
    assert su.read_limits(paired.paths, account="default") is None
    assert not paired.paths.limits.exists()
    # The active account decides which one a bare read means.
    sr.main(["accounts", "use", "claude", "work"], paired)
    assert su.read_limits(paired.paths)["five_hour"]["used_percentage"] == 40


def test_the_hub_hears_the_active_accounts_gauge_and_the_switch_at_once(paired, hub, tmp_path):
    add(paired, tmp_path)
    now = time.time()
    sent: list[dict] = []

    class Client:
        def call(self, method, path, body=None):
            sent.append(body)

    for name, used in (("default", 10), ("work", 40)):
        event = {
            "rate_limit_info": {
                "rateLimitType": "five_hour",
                "utilization": used / 100,
                "resetsAt": now + 3600,
            }
        }
        su.note_rate_limit(paired.paths, event, now=now, account=name)
    state: dict = {}
    assert su.send_limits(paired.paths, Client(), "mac", state, now=now)
    assert "account" not in sent[-1] and sent[-1]["five_hour"]["used_percentage"] == 10
    sr.main(["accounts", "use", "claude", "work"], paired)
    # Within the minimum gap, yet told at once: the account changed.
    assert su.send_limits(paired.paths, Client(), "mac", state, now=now + 1)
    assert sent[-1]["account"] == "work" and sent[-1]["five_hour"]["used_percentage"] == 40
    assert not su.send_limits(paired.paths, Client(), "mac", state, now=now + 2)


def codex_rollout(root: Path, thread: str, percent: int) -> Path:
    path = root / "sessions" / "2026" / "12" / "13" / f"rollout-2026-12-13T09-00-00-{thread}.jsonl"
    path.parent.mkdir(parents=True, exist_ok=True)
    meta = {"type": "session_meta", "payload": {"id": thread, "cwd": "/x", "source": "cli"}}
    path.write_text(json.dumps(meta) + "\n")
    return path


def test_codex_rollouts_and_their_gauges_are_kept_per_home(paired, tmp_path):
    paired.paths.codex = tmp_path / ".codex"
    alt = add(paired, tmp_path, "alt", "codex")
    own_thread = "0198a1b2-0000-7000-8000-000000000001"
    alt_thread = "0198a1b2-0000-7000-8000-000000000002"
    codex_rollout(paired.paths.codex, own_thread, 10)
    codex_rollout(alt, alt_thread, 20)
    found = {s.session_id: s.account for s in su.discover_codex(paired.paths)}
    assert found == {own_thread: "default", alt_thread: "alt"}
    assert su.codex_rollout(paired.paths, alt_thread) is not None
    account, refusal = sr.run_account(runner(paired), "codex", alt_thread, alt_thread)
    assert refusal is None and account.id == "alt"
    run = su.Run(None, "mac", None)  # type: ignore[arg-type]
    for name, used in (("default", 10), ("alt", 20)):
        window = {"used_percentage": used, "resets_at": time.time() + 3600}
        run.note_codex(name, {"observed_at": time.time(), "five_hour": window})
    assert set(run.codex_limits) == {"default", "alt"}
    for name, limits in run.codex_limits.items():
        assert su.keep_codex_limits(paired.paths, limits, account=name)
    assert (
        su.read_limits(paired.paths, codex=True, account="alt")["five_hour"]["used_percentage"]
        == 20
    )
    assert (
        su.read_limits(paired.paths, codex=True, account="default")["five_hour"]["used_percentage"]
        == 10
    )


def test_the_codex_hook_goes_to_every_codex_home(paired, tmp_path, capsys):
    paired.paths.codex = tmp_path / ".codex"
    alt = add(paired, tmp_path, "alt", "codex")
    capsys.readouterr()
    assert sr.main(["codex-hook", "install"], paired) == 0
    assert sr.codex_hook_installed(paired, None) and sr.codex_hook_installed(paired, alt)
    assert (alt / "hooks.json").is_file()
    assert sr.main(["codex-hook", "uninstall"], paired) == 0
    assert not sr.codex_hook_installed(paired, alt) and not sr.codex_hook_installed(paired)
    # The rights page of a run names the run's own home, never its path.
    rights = sr.codex_rights("default", paired, alt)
    assert [f["path"] for f in rights["files"]][0] == "$CODEX_HOME/hooks.json"


def test_mcp_servers_and_skills_come_from_the_runs_own_home(paired, tmp_path, repo):
    home = add(paired, tmp_path, "work")
    (home / ".claude.json").write_text(json.dumps({"mcpServers": {"workonly": {"command": "x"}}}))
    (home / "skills" / "mine").mkdir(parents=True)
    (home / "skills" / "mine" / "SKILL.md").write_text("x")
    found = runner(paired)
    config = sr.load_config(paired)
    own = sr.scan_mcp(paired, config)
    assert not [s for s in own["servers"] if s["name"] == "workonly"]
    work = found.paths.account("claude", "work")
    scanned = sr.scan_mcp(paired, config, {"claude": work})
    assert [s["name"] for s in scanned["servers"]] == ["workonly"]
    assert [s["name"] for s in scanned["skills"]] == ["mine"]
    rights = sr.mcp_rights(paired, config, "claude", str(repo), work)
    assert [s["name"] for s in rights["servers"]] == ["workonly"]
    # With the account active, the computer's own scan follows the next runs.
    sr.main(["accounts", "use", "claude", "work"], paired)
    assert [s["name"] for s in sr.scan_mcp(paired, config)["servers"]] == ["workonly"]
    assert "mc_" not in json.dumps(scanned) and str(home) not in json.dumps(scanned)


def test_the_agents_scan_reports_the_active_accounts_sign_in(paired, tmp_path, probes):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "use", "claude", "work"], paired)
    sr.scan_clis(runner(paired))
    claude = [extra for argv, extra in probes if argv[1:] == ["auth", "status"]]
    assert claude and all(extra and "CLAUDE_CONFIG_DIR" in extra for extra in claude[:1])


# --- Concurrent changes of the accounts file ------------------------------------------------


def test_changes_from_many_threads_are_all_kept(paired, tmp_path):
    (tmp_path / "accounts").mkdir()
    failures: list[BaseException] = []

    def declare(index: int) -> None:
        try:
            sr.account_add(
                paired, "claude", f"L{index}", str(tmp_path / "accounts" / f"a{index}"), f"a{index}"
            )
        except BaseException as error:  # noqa: BLE001 (reported below)
            failures.append(error)

    threads = [threading.Thread(target=declare, args=(i,)) for i in range(6)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(60)
    assert not failures
    assert sorted(a["id"] for a in accounts_file(paired)["accounts"]["claude"]) == [
        f"a{i}" for i in range(6)
    ]


def test_a_switch_a_limit_and_the_command_never_undo_each_other(paired, tmp_path):
    add(paired, tmp_path, "work")
    sr.main(["accounts", "auto", "on"], paired)
    found = runner(paired)
    reset = time.time() + 3600
    steps = [
        lambda: sr.note_agent_limit(found, "claude", None, reset),
        lambda: sr.switch_account(found, "claude:work"),
        lambda: sr.main(["accounts", "auto", "on"], paired),
        lambda: sr.remember_session_account(paired, NEW, "claude", "work"),
        lambda: sr.remember_session_account(paired, SESSION, "claude", "work"),
    ]
    threads = [threading.Thread(target=step) for step in steps for _ in range(4)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(60)
    state = su.read_accounts(paired.paths)
    assert state["auto"] is True and [a["id"] for a in state["accounts"]["claude"]] == ["work"]
    assert state["limited"]["claude:default"] > time.time()
    assert set(sr.session_accounts(paired)) == {NEW, SESSION}


def test_another_process_cannot_change_the_file_while_it_is_held(paired, tmp_path):
    add(paired, tmp_path, "work")
    script = str(base.FOLDER / "session_remote.py")
    environment = {
        **os.environ,
        "CLAUDE_CONFIG_DIR": str(paired.paths.claude),
        "SESSION_UPLOAD_HOME": str(paired.home),
    }
    with su.file_lock(paired.home / "accounts.lock"):
        # The real command, in a process of its own.
        child = subprocess.Popen(  # noqa: S603 (this Python, the runner's own script)
            [sys.executable, script, "accounts", "auto", "on"], env=environment
        )
        time.sleep(1.0)
        assert child.poll() is None, "the other process waits for the lock"
        assert su.read_accounts(paired.paths)["auto"] is False
    assert child.wait(30) == 0
    assert su.read_accounts(paired.paths)["auto"] is True


def test_a_lock_whose_owner_is_gone_is_taken_over(paired):
    lock = paired.home / "accounts.lock"
    paired.home.mkdir(parents=True, exist_ok=True)
    lock.write_text("999999999")
    sr.set_accounts_auto(paired, True)
    assert su.read_accounts(paired.paths)["auto"] is True


def test_a_lock_that_is_never_let_go_is_said_in_words(paired, capsys):
    with su.file_lock(paired.home / "accounts.lock"):
        with pytest.raises(OSError):
            with su.file_lock(paired.home / "accounts.lock", wait=0.2):
                pass


# --- Rewind and fork follow the account that holds the session ------------------------------

rewinding = pytest.importorskip("test_session_remote_rewind")


@pytest.fixture
def second_home(paired, tmp_path, repo):
    """A session written by an account other than the active one, in a repository."""
    base.with_origin(repo, tmp_path)
    home = add(paired, tmp_path, "work")
    kept = rewinding.write_transcript(paired, repo)
    target = home / "projects" / "-dev-widgets" / kept.name
    target.parent.mkdir(parents=True)
    kept.rename(target)
    return home


def test_a_rewound_session_stays_on_the_account_that_holds_it(
    paired, hub, repo, stand_in, second_home
):
    script, record = stand_in
    found = rewinding.switched(paired, "allow")
    assert paired.paths.active_account("claude") == "default"
    assert rewinding.ask(found, "rewind", message_uuid=rewinding.U2)["result"] == "done"
    assert sr.rewind_point(paired.paths, SESSION, rewinding.U2) == {"resume_at": rewinding.A1}
    start_and_wait(paired, hub, script, command("send", message_uuid=base.UUID_A, attempt=1))
    done = json.loads(record.read_text())
    assert done["config"] == os.path.realpath(second_home)
    argv = done["argv"]
    assert argv[argv.index("--resume-session-at") + 1] == rewinding.A1


def test_a_fork_runs_on_the_sources_account_not_the_active_one(
    paired, hub, repo, stand_in, second_home
):
    script, record = stand_in
    rewinding.switched(paired, "allow")
    start_and_wait(paired, hub, script, rewinding.forking())
    done = json.loads(record.read_text())
    assert done["config"] == os.path.realpath(second_home)
    assert "--fork-session" in done["argv"]
    assert hub.events[-1]["event"] == "done"
    assert sr.session_accounts(paired)[NEW] == {"agent": "claude", "account": "work"}


def test_a_forks_copy_goes_into_the_sources_home_and_is_removed_with_the_run(
    paired, hub, repo, stand_in, second_home
):
    script, record = stand_in
    rewinding.switched(paired, "allow")
    start_and_wait(paired, hub, script, rewinding.forking(branch="feat/fork"))
    assert json.loads(record.read_text())["config"] == os.path.realpath(second_home)
    # (the stand-in writes its own line to the resumed id under "-fake"; Claude Code would not)
    left = {p.parent.name for p in (second_home / "projects").glob(f"*/{SESSION}.jsonl")}
    assert left - {"-fake"} == {"-dev-widgets"}, "the copy made for the run is gone with it"
    assert not list(paired.paths.projects.glob("*/*.jsonl"))


def test_the_fork_check_reads_the_source_in_whichever_home_holds_it(paired, repo, second_home):
    found = rewinding.switched(paired, "allow")
    assert sr.fork_refusal(found, rewinding.forking()) is None
    asked = {"session_id": SESSION, "message_uuid": rewinding.U2}
    assert sr.fork_source(paired.paths, asked, str(repo))[0] == SESSION
