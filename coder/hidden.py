"""The coder's own secrets, kept out of what its engines hand to the commands they run: one list
for all of them (Claude Code in coder/app.py, coder/codex.py, coder/opencode.py)."""

from __future__ import annotations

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
