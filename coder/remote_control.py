"""Claude Code's Remote Control server, always on, in the repositories' folder.

The user opens sessions from claude.ai/code or the Claude app; each one runs here, on their
subscription. It needs a full Claude login (`claude auth login`, kept on the /work volume):
the setup-token of the jobs can't open Remote Control and would shadow the login, so it is
taken out of this process's environment. It starts once the user has turned it on
(coder/setup-remote-control.sh writes ENABLED) and restarts when it exits (it gives up after
about ten minutes without network). Once the login has ended it waits for the next one
(coder/claude_login.py). A pseudo-terminal stands in for the terminal it expects.
"""

from __future__ import annotations

import json
import logging
import os
import subprocess
import time
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from coder.hidden import CODEX_KEY, LLM_KEY

log = logging.getLogger("coder.remote_control")

CONFIG = Path(os.environ.get("CLAUDE_CONFIG_DIR", "/work/.claude"))
REPOS = Path(os.environ.get("CODER_REPOS", "/work/repos"))
ENABLED = CONFIG / "remote-control-on"
LOG = Path(os.environ.get("CODER_WORK", "/work")) / "remote-control.log"
NAME = os.environ.get("CODER_RC_NAME", "Home agent code")
LOG_MAX_BYTES = 20_000_000
PAUSE_SECONDS = 30
# Variables that outrank the login or switch Remote Control off.
DROPPED = (
    "CLAUDE_CODE_OAUTH_TOKEN",
    "ANTHROPIC_API_KEY",
    "ANTHROPIC_AUTH_TOKEN",
    "ANTHROPIC_BASE_URL",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
)
# The keys of the coder's other engines: nothing a session here needs.
OTHERS = (CODEX_KEY, LLM_KEY)


def command() -> list[str]:
    rc = f"claude remote-control --name {NAME!r} --spawn same-dir --permission-mode default"
    return ["script", "-qfec", rc, "/dev/null"]


def environment() -> dict[str, str]:
    return {k: v for k, v in os.environ.items() if k not in (*DROPPED, *OTHERS)}


def login_state() -> dict[str, Any]:
    """The full login, without its tokens: whether there ever was one (``known``), whether it
    still works, and when it ends for good (an ISO time, or None when Claude Code does not
    say). Claude Code renews the login by itself until then, and empties it afterwards."""
    try:
        login = json.loads((CONFIG / ".credentials.json").read_text())["claudeAiOauth"]
        token, ends = login.get("refreshToken"), login.get("refreshTokenExpiresAt")
        ends = float(ends) / 1000 if ends else None
        until = datetime.fromtimestamp(ends, UTC).isoformat() if ends else None
    except (OSError, ValueError, TypeError, KeyError, AttributeError, OverflowError):
        return {"known": False, "signed_in": False, "expires_at": None}
    signed_in = bool(token) and (ends is None or ends > time.time())
    return {"known": True, "signed_in": signed_in, "expires_at": until}


def ready() -> bool:
    return ENABLED.exists() and login_state()["signed_in"]


def trim_log() -> None:
    """Remote Control redraws its screen into the log for as long as it runs."""
    if LOG.exists() and LOG.stat().st_size > LOG_MAX_BYTES:
        LOG.write_bytes(b"")


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
    REPOS.mkdir(parents=True, exist_ok=True)
    while True:
        if ready():
            log.info("Starting Remote Control in %s", REPOS)
            trim_log()
            with LOG.open("a") as out:
                code = subprocess.call(
                    command(),
                    cwd=REPOS,
                    env=environment(),
                    stdin=subprocess.DEVNULL,
                    stdout=out,
                    stderr=subprocess.STDOUT,
                )
            log.warning("Remote Control stopped (exit %s)", code)
        time.sleep(PAUSE_SECONDS)


if __name__ == "__main__":
    main()
