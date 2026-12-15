"""Puts text where your cursor is."""
from __future__ import annotations

import platform
import threading
import time

import pyperclip
from pynput.keyboard import Controller, Key

SYSTEM = platform.system()
_kb = Controller()
_MOD = Key.cmd if SYSTEM == "Darwin" else Key.ctrl


def _press_combo(mod, key):
    with _kb.pressed(mod):
        _kb.press(key)
        _kb.release(key)


def deliver(text: str, press_enter: bool, cfg: dict) -> None:
    out = cfg.get("output", {})
    if text:
        if out.get("add_trailing_space", True) and not text.endswith(("\n", " ")) and not press_enter:
            text += " "
        if out.get("method", "paste") == "type":
            _kb.type(text)
        else:
            old = None
            try:
                old = pyperclip.paste()
            except Exception:
                pass
            pyperclip.copy(text)
            time.sleep(0.05)
            _press_combo(_MOD, "v")
            if out.get("restore_clipboard", True) and old is not None:
                # give the target app time to read the clipboard before restoring it
                threading.Timer(0.6, lambda: pyperclip.copy(old)).start()
    if press_enter:
        time.sleep(0.12)
        _kb.press(Key.enter)
        _kb.release(Key.enter)


def to_clipboard(text: str) -> None:
    pyperclip.copy(text)
