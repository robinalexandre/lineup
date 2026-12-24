"""The setup-token the agent renewed, for the jobs (docs/models.md).

The agent hands it over with the coder's token. It stands for the one of the container's
settings it replaced, from the next turn on and after a restart (coder/entrypoint.sh), until
the settings hold another.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path

VARIABLE = "CLAUDE_CODE_OAUTH_TOKEN"
FILE = Path(os.environ.get("CLAUDE_CONFIG_DIR", "/work/.claude")) / "setup-token.json"
TOKEN = re.compile(r"\Ask-ant-oat01-[A-Za-z0-9_-]{20,500}\Z")


def fingerprint(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()[:16]


def current(configured: str) -> str:
    """The token to use where the settings hold ``configured``."""
    try:
        kept = json.loads(FILE.read_text())
        if kept["replaces"] == fingerprint(configured) and TOKEN.match(kept["token"]):
            return kept["token"]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return configured


def keep(token: str, replaces: str) -> None:
    FILE.parent.mkdir(parents=True, exist_ok=True)
    temporary = FILE.with_suffix(".tmp")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w") as out:
        json.dump({"replaces": replaces, "token": token}, out)
    os.replace(temporary, FILE)
    os.environ[VARIABLE] = token


if __name__ == "__main__":
    print(current(os.environ.get(VARIABLE, "")), end="")
