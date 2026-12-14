"""An automation's precheck on the session runner: a command of the hub's that runs in the
folder before a start, only once its digest was accepted on this computer."""

from __future__ import annotations

import time

import test_session_remote as base
from test_session_remote import command, runner, sr

from lineup_agent.automations import precheck_digest

hub, files, repo, paired, fake_claude = (
    base.hub,
    base.files,
    base.repo,
    base.paired,
    base.fake_claude,
)


def accept(files, check: str, **more) -> str:
    digest = sr.precheck_full_digest(check)
    config = sr.load_config(files)
    config["precheck"] = {"widgets": {"accepted": [digest], **more}}
    sr.save_config(files, config)
    return digest


def test_both_sides_compute_the_same_digest():
    assert sr.precheck_digest("test -n x") == precheck_digest("test -n x")
    assert sr.PRECHECK_DIGEST.fullmatch(sr.precheck_full_digest("a"))


def test_a_command_not_accepted_here_never_runs(paired, repo):
    config = sr.load_config(paired)
    why = sr.run_precheck(paired, config, "widgets", str(repo), "touch ran")
    assert why is not None and why.startswith("precheck_not_accepted")
    assert sr.precheck_digest("touch ran") in why
    assert not (repo / "ran").exists()


def test_an_accepted_command_runs_in_the_folder_and_its_exit_decides(paired, repo):
    check = "touch ran; test -f go"
    accept(paired, check)
    config = sr.load_config(paired)
    why = sr.run_precheck(paired, config, "widgets", str(repo), check)
    assert why == "skipped_precheck: failed (exit 1)" and (repo / "ran").exists()
    (repo / "go").write_text("")
    assert sr.run_precheck(paired, config, "widgets", str(repo), check) is None
    assert (paired.precheck_logs / "widgets.log").read_text().startswith("$ touch ran")


def test_a_precheck_past_its_timeout_stops_the_run(paired, repo):
    accept(paired, "sleep 30", timeout=1)
    config = sr.load_config(paired)
    began = time.monotonic()
    why = sr.run_precheck(paired, config, "widgets", str(repo), "sleep 30")
    assert why == "skipped_precheck: stopped after 1 s" and time.monotonic() - began < 15


def test_the_hub_cannot_accept_its_own_command(paired, repo):
    config = sr.load_config(paired)
    config["precheck"] = {"widgets": {"accepted": ["not-a-digest", 7, "../../x"]}}
    assert sr.precheck_settings(config, "widgets")["accepted"] == []
    why = sr.run_precheck(paired, config, "widgets", str(repo), "true")
    assert why is not None and why.startswith("precheck_not_accepted")


def test_a_start_whose_precheck_fails_is_ended_canceled_and_never_runs(paired, hub, repo):
    check = "test -f go"
    accept(paired, check)
    hub.offer(command(precheck=check))
    found = runner(paired)
    found.step(0)
    found.join(10)
    assert [(e["event"], e.get("detail", "").split(":")[0]) for e in hub.events] == [
        ("canceled", "skipped_precheck")
    ]


def test_a_start_whose_precheck_passes_goes_ahead(paired, hub, repo, fake_claude):
    script, _record = fake_claude
    check = "true"
    accept(paired, check)
    hub.offer(command(precheck=check))
    found = runner(paired, script)
    found.step(0)
    found.join(60)
    names = [e["event"] for e in hub.events]
    assert "started" in names and "canceled" not in names


def test_a_precheck_is_only_for_a_start(paired, hub):
    assert sr._sane(command(precheck="true"))
    assert not sr._sane(command(kind="send", precheck="true"))
    assert not sr._sane(command(precheck=""))
    assert not sr._sane(command(precheck=["true"]))
    assert not sr._sane(command(precheck="x" * (sr.MAX_PRECHECK + 1)))


def wait_here(paired, repo, check):
    """The hub's command reaches this computer, not accepted yet."""
    config = sr.load_config(paired)
    why = sr.run_precheck(paired, config, "widgets", str(repo), check)
    assert why is not None and why.startswith("precheck_not_accepted")


def test_a_digest_typed_from_elsewhere_accepts_nothing(paired, repo, capsys, monkeypatch):
    monkeypatch.setattr("builtins.input", lambda _prompt="": "y")
    digest = sr.precheck_full_digest("make check")
    assert sr.main(["precheck", "widgets", "--accept", digest[:16]], paired) == 2
    assert sr.precheck_settings(sr.load_config(paired), "widgets")["accepted"] == []
    capsys.readouterr()


def test_accepting_shows_the_whole_command_and_asks(paired, repo, capsys, monkeypatch):
    check = "true && echo " + "x" * 200
    wait_here(paired, repo, check)
    full = sr.precheck_full_digest(check)
    answers = iter(["n", "y"])
    monkeypatch.setattr("builtins.input", lambda _prompt="": next(answers))
    assert sr.main(["precheck", "widgets", "--accept", full[:16]], paired) == 1
    assert check in capsys.readouterr().out
    assert sr.precheck_settings(sr.load_config(paired), "widgets")["accepted"] == []
    assert sr.main(["precheck", "widgets", "--accept", full[:16], "--timeout", "30"], paired) == 0
    config = sr.load_config(paired)
    assert sr.precheck_settings(config, "widgets") == {"accepted": [full], "timeout": 30}
    assert sr.run_precheck(paired, config, "widgets", str(repo), check) is None
    assert sr.pending_prechecks(paired, "widgets") == {}
    assert sr.main(["precheck", "widgets", "--revoke", full[:16]], paired) == 0
    assert sr.precheck_settings(sr.load_config(paired), "widgets")["accepted"] == []
    assert sr.main(["precheck", "elsewhere"], paired) == 2
    capsys.readouterr()


def test_a_pending_command_of_another_folder_cannot_be_accepted_here(
    paired, repo, tmp_path, capsys, monkeypatch
):
    other = tmp_path / "dev" / "other"
    other.mkdir()
    assert sr.main(["allow", str(other)], paired) == 0
    config = sr.load_config(paired)
    sr.run_precheck(paired, config, "other", str(other), "make other")
    monkeypatch.setattr("builtins.input", lambda _prompt="": "y")
    digest = sr.precheck_full_digest("make other")[:16]
    assert sr.main(["precheck", "widgets", "--accept", digest], paired) == 2
    capsys.readouterr()


def test_a_command_with_an_escape_sequence_is_never_kept_run_or_shown_raw(
    paired, repo, capsys, monkeypatch
):
    sneaky = "true\x1b[2K\rmake lint"
    config = sr.load_config(paired)
    why = sr.run_precheck(paired, config, "widgets", str(repo), sneaky)
    assert why is not None and "cannot be shown" in why
    assert sr.pending_prechecks(paired, "widgets") == {}
    assert "\x1b" not in why
    # Were one kept by an older file, accepting prints it with visible escapes.
    full = sr.precheck_full_digest(sneaky)
    sr._write_precheck_file(
        paired, "pending.json", {full: {"repo": "widgets", "command": sneaky, "at": "x"}}
    )
    monkeypatch.setattr("builtins.input", lambda _prompt="": "n")
    sr.main(["precheck", "widgets", "--accept", full[:16]], paired)
    out = capsys.readouterr().out
    assert "\x1b" not in out and "\\x1b[2K\\rmake lint" in out
    assert sr.shown_safely("a\tb\nc") == "a\tb\nc"


def test_the_accepted_digest_is_the_whole_sha256():
    assert len(sr.precheck_full_digest("x")) == 64
    config = {"precheck": {"widgets": {"accepted": [sr.precheck_digest("x")]}}}
    assert sr.precheck_settings(config, "widgets")["accepted"] == []


def test_a_redelivered_start_reuses_its_passing_verdict_and_never_skips_the_gate(
    paired, hub, repo, fake_claude
):
    script, _record = fake_claude
    check = "touch ran-again"
    accept(paired, check)
    delivery = sr.Delivery(command(precheck=check, attempt=2), "run-1")
    found = runner(paired, script)
    assert found._precheck_stops(delivery) is False
    assert (repo / "ran-again").exists()
    (repo / "ran-again").unlink()
    # Passed already for this command id: reused, not run again.
    assert found._precheck_stops(delivery) is False
    assert not (repo / "ran-again").exists()
    # No verdict recorded (a new id), on a redelivery: it runs, and fails closed.
    other = sr.Delivery(command(precheck="test -f go", attempt=2), "run-2")
    other.command["id"] = "rc_00000000000000b2"
    accept(paired, "test -f go")
    found = runner(paired, script)
    assert found._precheck_stops(other) is True
    assert [e["event"] for e in hub.events] == ["canceled"]
    (repo / "go").write_text("")
    assert found._precheck_stops(other) is False
    # A verdict never carries over to another command text.
    swapped = sr.Delivery(command(precheck="true", attempt=2), "run-3")
    swapped.command["id"] = "rc_00000000000000b2"
    assert found._precheck_stops(swapped) is True


def test_a_folder_taken_back_forgets_its_accepted_commands(paired):
    accept(paired, "true")
    assert sr.main(["disallow", "widgets"], paired) == 0
    assert (
        "precheck" not in sr.load_config(paired)
        or "widgets" not in sr.load_config(paired)["precheck"]
    )


def test_the_runner_reports_the_version_that_runs_prechecks():
    assert tuple(int(p) for p in sr.VERSION.split(".")) >= (1, 10)
