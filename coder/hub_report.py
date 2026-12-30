"""The coder's sessions sent to the hub every minute, with where each one stands.

The session uploader's hooks (coder/setup.py) only run in sessions that read the user
settings: the Remote Control ones. The jobs run through the Agent SDK with the project's
settings only, so their Stop hook never fires and their transcripts never left the
container. This loop runs the uploader for every transcript (``upload``), then tells the
hub which sessions are open and the state coder/sessions.py reads for each (running,
waiting, silent, cut) on ``PUT /sessions/open``.

It uses the uploader's own token and Hub address (CLAUDE_CONFIG_DIR/session-upload, on the
volume): until the coder is paired (docs/sessions.md) it waits quietly.
"""

from __future__ import annotations

import argparse
import importlib.util
import logging
import os
import sys
import time
from pathlib import Path
from types import ModuleType
from typing import Any

from coder import cleanup
from coder import sessions as claude_sessions

log = logging.getLogger("coder.hub_report")

UPLOADER = Path(
    os.environ.get(
        "CODER_UPLOADER",
        Path(__file__).resolve().parents[1] / "clients" / "session_upload" / "session_upload.py",
    )
)
EVERY_SECONDS = float(os.environ.get("CODER_HUB_REPORT_SECONDS", "60"))
UPLOAD_BUDGET = 30.0
OPEN_BUDGET = 10.0
# The states sent: the sessions written to lately, as GET /sessions lists them.
WITHIN_SECONDS = 48 * 3600
# The hub takes at most this many states in one report; the latest go.
MAX_STATES = 500
# When the container started: a session mid-turn written to before was cut by the restart.
BOOTED = time.time()


def uploader() -> ModuleType:
    spec = importlib.util.spec_from_file_location("session_upload", UPLOADER)
    if spec is None or spec.loader is None:
        raise ImportError(f"no session uploader at {UPLOADER}")
    module = importlib.util.module_from_spec(spec)
    # Its dataclasses look their module up while they are built.
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def states(now: float, config: Path | None = None) -> dict[str, str]:
    """Where each session stands. One whose job the agent closed waits for nobody: it has no
    state, unless it was written to since."""
    found = claude_sessions.sessions(BOOTED, now, within_seconds=WITHIN_SECONDS, config=config)
    closed = {sid: claude_sessions.iso(at) for sid, at in cleanup.closed_sessions().items()}
    shown = [s for s in found if s["last_activity"] > closed.get(s["id"], "")]
    return {s["id"]: s["status"] for s in shown[:MAX_STATES]}


def report(su: ModuleType, paths: Any, now: float | None = None) -> dict[str, Any]:
    """One pass: the transcripts, then the open sessions and their states. ``paired`` is
    False while the uploader has no token or Hub address."""
    try:
        if su.settings(paths) is None:
            return {"paired": False}
    except ValueError as error:
        return {"paired": False, "error": str(error)}
    sent = su.upload(paths, budget=UPLOAD_BUDGET)
    found = states(time.time() if now is None else now, paths.claude)
    opened = su.send_open(paths, None, OPEN_BUDGET, found)
    return {"paired": True, "upload": sent, "open": opened, "states": len(found)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--loop", action="store_true", help="report every minute")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
    su = uploader()
    paths = su.Paths.default(hook=True)
    told = None
    while True:
        try:
            done = report(su, paths)
        except Exception:  # noqa: BLE001 (the loop outlives a bad pass)
            log.exception("Reporting the sessions to the hub failed")
            done = {"paired": True}
        if done["paired"] != told:
            told = done["paired"]
            if told:
                log.info("Sending the coder's sessions and their states to the hub")
            else:
                log.info("Not paired with the hub: the sessions stay here (docs/sessions.md)")
        if failed := done.get("open", {}).get("error") or done.get("upload", {}).get("error"):
            log.warning("Hub report: %s", failed)
        if not args.loop:
            return
        time.sleep(EVERY_SECONDS)


if __name__ == "__main__":
    main()
