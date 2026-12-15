"""The reasoning effort on the runner (clients/session_upload/session_remote.py, runner 1.14):
what each agent offers, the flag on its command line, and a live process kept only for the
message that asks for the same model and effort."""

from __future__ import annotations

import pytest
import test_session_remote as base
from test_session_remote import command, runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo


def test_each_agent_reports_the_efforts_it_takes(paired):
    agents = {a["id"]: a for a in runner(paired).report(0)["agents"]}
    assert agents["claude"]["efforts"] == ["low", "medium", "high"]
    assert agents["codex"]["efforts"] == ["low", "medium", "high"]
    assert agents["claude"]["supports"]["compact"] is True
    assert agents["codex"]["supports"]["compact"] is False


def test_the_effort_goes_on_each_agents_command_line_in_a_fixed_spelling(tmp_path):
    settings = tmp_path / "s.json"
    args = sr.claude_args("claude", command(effort="high"), settings)
    assert args[args.index("--effort") + 1] == "high"
    assert "--effort" not in sr.claude_args("claude", command(), settings)
    codex = sr.codex_args("codex", command(effort="low"), None)
    assert codex[codex.index("-c") + 1 :][:1] != []
    assert 'model_reasoning_effort="low"' in codex


@pytest.mark.parametrize("effort", ["--yolo", 'high"; rm', "max", 3])
def test_an_effort_off_the_list_is_never_run(effort, tmp_path):
    assert not sr._sane(command(effort=effort))
    with pytest.raises(RuntimeError):
        sr.claude_args("claude", command(effort=effort), tmp_path / "s.json")
    with pytest.raises(RuntimeError):
        sr.codex_args("codex", command(effort=effort), None)
    assert sr._sane(command(effort="medium"))


def test_a_live_process_takes_only_a_message_with_its_own_model_and_effort(paired, hub):
    live = sr.Live.__new__(sr.Live)
    live.mode, live.model, live.effort = "default", "sonnet", "high"
    live.closing = False

    class Running:
        @staticmethod
        def poll():
            return None

    live.process = Running()
    send = {"kind": "send", "permission_mode": "default"}
    assert live.accepts({**send, "model": "sonnet", "effort": "high"})
    assert not live.accepts({**send, "model": "sonnet", "effort": "low"})
    assert not live.accepts({**send, "model": "opus", "effort": "high"})
    assert not live.accepts({**send})
