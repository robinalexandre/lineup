"""The coder's own secrets, kept out of what its engines hand to the commands they run: one list
for all of them (Claude Code in coder/app.py, coder/codex.py, coder/opencode.py)."""

from __future__ import annotations

import ctypes
import sys

CLAUDE_TOKEN = "CLAUDE_CODE_OAUTH_TOKEN"  # noqa: S105 (its name)
CODEX_KEY = "CODEX_API_KEY"
LLM_KEY = "CODER_LLM_API_KEY"
HIDDEN = (
    "CODER_TOKEN",
    CLAUDE_TOKEN,
    CODEX_KEY,
    LLM_KEY,
    "OPENAI_API_KEY",
    "ANTHROPIC_API_KEY",
    "ANTHROPIC_AUTH_TOKEN",
)
PR_SET_DUMPABLE = 4


def close_proc() -> None:
    """The jobs service's own environment out of /proc, where any process of this user, a
    job's command first, could read what it was started with, whichever engine runs. It holds
    for this process only: a program it starts begins anew, so the engines are untouched."""
    if sys.platform == "linux":
        ctypes.CDLL(None, use_errno=True).prctl(PR_SET_DUMPABLE, 0, 0, 0, 0)
