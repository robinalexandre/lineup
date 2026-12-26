"""The jobs service of the coder: `python -m coder` (coder/entrypoint.sh)."""

from __future__ import annotations

import uvicorn

from coder.hidden import close_proc

if __name__ == "__main__":
    close_proc()
    uvicorn.run("coder.app:app", host="0.0.0.0", port=8100)  # noqa: S104 (its container)
