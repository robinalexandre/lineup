"""The setup page's QR codes (scripts/setup_web.py): the encoder is the server's own
(src/lineup_agent/qr.py), in the standard library alone."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
from lineup_agent.qr import qr_matrix, qr_svg  # noqa: E402

__all__ = ["qr_matrix", "qr_svg"]
