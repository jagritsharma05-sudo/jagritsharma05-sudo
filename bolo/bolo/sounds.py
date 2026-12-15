"""Little start/stop sounds so you know when the mic is on — without looking."""
from __future__ import annotations

import platform
import subprocess
import threading

SYSTEM = platform.system()
_MAC = {"start": "/System/Library/Sounds/Tink.aiff", "stop": "/System/Library/Sounds/Pop.aiff",
        "error": "/System/Library/Sounds/Basso.aiff"}


def play(kind: str) -> None:
    def _go():
        try:
            if SYSTEM == "Darwin":
                subprocess.run(["afplay", "-v", "0.4", _MAC[kind]], timeout=2)
            elif SYSTEM == "Windows":
                import winsound

                winsound.Beep({"start": 880, "stop": 660, "error": 220}[kind], 70)
        except Exception:
            pass

    threading.Thread(target=_go, daemon=True).start()
