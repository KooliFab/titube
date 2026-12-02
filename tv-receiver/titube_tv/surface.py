"""Local X11 playback surface shared between the GTK UI and TV receiver."""

from __future__ import annotations

import os
from pathlib import Path

STATE_DIR = Path.home() / ".local" / "state"
PID_FILE = STATE_DIR / "titube-tv-home.pid"
SURFACE_FILE = STATE_DIR / "titube-tv-home.x11"


def publish_surface(xid: int) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    temporary = SURFACE_FILE.with_suffix(f".{os.getpid()}.tmp")
    try:
        temporary.write_text(f"{os.getpid()} {xid}\n", encoding="ascii")
        temporary.replace(SURFACE_FILE)
    finally:
        temporary.unlink(missing_ok=True)


def read_surface(expected_token: str | Path) -> int | None:
    token = os.fsencode(str(expected_token))
    try:
        pid, xid = map(int, SURFACE_FILE.read_text(encoding="ascii").split())
        if pid > 0 and xid > 0:
            arguments = Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0")
            if any(token in arg for arg in arguments):
                return xid
    except (OSError, ValueError):
        pass
    return None
