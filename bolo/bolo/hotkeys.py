"""Global keyboard shortcuts (pynput). Hold = push-to-talk, quick tap = hands-free."""
from __future__ import annotations

import time
from typing import Callable

from pynput import keyboard
from pynput.keyboard import Key, KeyCode

TAP_SECONDS = 0.35

_ALIASES = {
    "ctrl_l": "ctrl", "ctrl_r": "ctrl", "control": "ctrl",
    "alt_l": "alt", "alt_gr": "alt", "option": "alt",
    "shift_l": "shift", "shift_r": "shift",
    "cmd_l": "cmd", "cmd_r": "cmd", "command": "cmd", "super": "cmd", "win": "cmd",
    "escape": "esc", "return": "enter",
}


def key_name(k) -> str:
    if isinstance(k, Key):
        return k.name
    if isinstance(k, KeyCode):
        if k.char:
            return k.char.lower()
        if k.vk is not None:
            return f"vk{k.vk}"
    return str(k)


def generic(name: str) -> str:
    return _ALIASES.get(name, name)


def parse_combo(spec: str) -> list[str]:
    return [s.strip().lower() for s in str(spec).split("+") if s.strip()]


class Hotkeys:
    """Calls back on the listener thread; the app marshals to its own thread."""

    def __init__(self, get_cfg: Callable[[], dict], on_hold_start, on_hold_end, on_tap,
                 on_hands_free, on_cancel, on_other_key):
        self.get_cfg = get_cfg
        self.on_hold_start, self.on_hold_end, self.on_tap = on_hold_start, on_hold_end, on_tap
        self.on_hands_free, self.on_cancel, self.on_other_key = on_hands_free, on_cancel, on_other_key
        self.down: set[str] = set()
        self._hold_t = None
        self._combo_fired = False
        self._listener = None

    def _specs(self):
        hk = self.get_cfg().get("hotkeys", {})
        return (str(hk.get("hold_to_talk", "alt_r")).lower(),
                parse_combo(hk.get("hands_free", "ctrl+alt+space")),
                str(hk.get("cancel", "esc")).lower())

    def _is(self, pressed: str, spec: str) -> bool:
        # exact (alt_r) or generic (alt) match
        return pressed == spec or (spec == generic(spec) and generic(pressed) == spec)

    def _press(self, k):
        name = key_name(k)
        hold, combo, cancel = self._specs()
        first = name not in self.down
        self.down.add(name)
        if combo and self._combo_held(combo):
            if not self._combo_fired:
                self._combo_fired = True
                if self._hold_t is not None:  # hold key is part of the combo: not a hold after all
                    self._hold_t = None
                    self.on_cancel()
                self.on_hands_free()
            return
        if self._is(name, hold):
            if first and self._hold_t is None:
                self._hold_t = time.monotonic()
                self.on_hold_start()
            return
        if self._is(name, cancel):
            self.on_cancel()
            return
        if first and not any(self._is(name, c) for c in combo):
            self.on_other_key()

    def _release(self, k):
        name = key_name(k)
        hold, combo, _ = self._specs()
        self.down.discard(name)
        if not self._combo_held(combo):
            self._combo_fired = False
        if self._is(name, hold) and self._hold_t is not None:
            held = time.monotonic() - self._hold_t
            self._hold_t = None
            if held < TAP_SECONDS:
                self.on_tap()
            else:
                self.on_hold_end()

    def _combo_held(self, combo: list[str]) -> bool:
        generic_down = {generic(d) for d in self.down} | self.down
        return all(c in generic_down for c in combo)

    def start(self):
        self._listener = keyboard.Listener(on_press=self._press, on_release=self._release)
        self._listener.daemon = True
        self._listener.start()

    def stop(self):
        if self._listener:
            self._listener.stop()
