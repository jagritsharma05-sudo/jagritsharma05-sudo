"""Decides what happens to a transcript: type it, copy it, or ignore it (you were just talking)."""
from __future__ import annotations

from . import focus, textproc


def decide(result: textproc.Processed, mode: str, info: dict, cfg: dict) -> str:
    """Returns 'type', 'clipboard', 'ignore' or 'empty'."""
    if not result.text and not result.press_enter:
        return "empty"
    sf = cfg.get("smart_filter", {})
    writing = True
    if mode == "hands_free" and sf.get("enabled", True):
        writing = focus.matches(info or {}, sf.get("write_into", []))
        if textproc.word_count(result.text) < int(sf.get("ignore_if_shorter_than_words", 1)):
            writing = False
    if writing:
        return "type"
    elsewhere = sf.get("elsewhere", "ignore")
    return {"type": "type", "clipboard": "clipboard"}.get(elsewhere, "ignore")
