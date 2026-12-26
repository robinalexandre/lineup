"""The coding agents Lineup knows, by the ids the uploader and the runner send, and the names
the user reads. A session that names none is Claude Code's: uploaders older than 1.7 and
runners older than 1.5 knew no other."""

from __future__ import annotations

from collections.abc import Iterable

CODING_AGENTS = ("claude", "codex", "gemini", "opencode", "copilot", "cursor")
AGENT_NAMES = {
    "claude": "Claude Code",
    "codex": "Codex",
    "gemini": "Gemini CLI",
    "opencode": "OpenCode",
    "copilot": "GitHub Copilot CLI",
    "cursor": "Cursor CLI",
}

# Reached through the Agent Client Protocol (runner 1.21): "plan" is no permission mode of
# theirs from Lineup; a read-only one, when they have it, is among their own modes.
NO_PLAN_MODE = ("gemini", "opencode", "copilot", "cursor")

# Their normal mode edits files and runs commands without asking: OpenCode's default agent does
# unless its own settings say otherwise, and Cursor's could not be confirmed to ask
# (session_remote.py, ACP_QUIRKS). "Ask before acting" is no limit for them.
ACTS_UNASKED = ("opencode", "cursor")


def agent_name(agent: str | None) -> str:
    return AGENT_NAMES.get(agent or CODING_AGENTS[0], agent or "")


def resume_command(agent: str | None, session_id: str, native_id: str | None = None) -> str | None:
    """The line that reopens a session in a terminal, by the agent's own id for it when the
    hub named it first; None for an agent whose CLI takes no id Lineup knows."""
    native = native_id or session_id
    return {
        "claude": f"claude --resume {session_id}",
        "codex": f"codex resume {native}",
        "gemini": f"gemini --resume {native}",
        "copilot": f"copilot --resume={native}",
    }.get(agent or CODING_AGENTS[0])


def preferred(installed: Iterable[str | None]) -> str:
    """The agent of a request that names none: Claude Code where it is installed, as before
    the others existed, else the first installed one; Claude Code when nothing is, so the
    refusal names an agent."""
    found = set(installed)
    return next((agent for agent in CODING_AGENTS if agent in found), CODING_AGENTS[0])
