"""Bolo (बोलो) — a free, private, customizable voice-dictation app (Wispr Flow alternative)."""
__version__ = "0.1.0"

import sys as _sys

# Bolo's code lives inside the signed Bolo.app on macOS: never write .pyc files next to it
# (anything added after signing breaks the app's seal). Cost: a few ms more at start.
_sys.dont_write_bytecode = True
