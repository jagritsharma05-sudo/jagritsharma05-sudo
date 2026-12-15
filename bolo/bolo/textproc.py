"""Turns raw Whisper output into clean text. Pure functions — easy to test and tweak."""
from __future__ import annotations

import re
from dataclasses import dataclass

# Whisper sometimes "hallucinates" these on silence/noise. Never type them.
HALLUCINATIONS = {
    "thank you.", "thanks for watching!", "thank you for watching.", "thanks for watching.",
    "subscribe", "please subscribe.", "you", "bye.", ".", "...", "♪", "[music]", "(music)",
    "[blank_audio]", "धन्यवाद", "धन्यवाद।", "subtitles by the amara.org community",
}


@dataclass
class Processed:
    text: str
    press_enter: bool = False


def _norm(s: str) -> str:
    return re.sub(r"[^\w\s]", "", s.lower(), flags=re.UNICODE).strip()


_HALLU_RE = re.compile(r"(?i)\b(thanks?|thank you)( so much)? for watching\b|\bsee you (in the )?next (time|video)\b"
                       r"|\blike and subscribe\b")


def is_hallucination(text: str) -> bool:
    t = text.strip().lower()
    return not t or t in HALLUCINATIONS or bool(_HALLU_RE.search(t))


def remove_fillers(text: str, fillers: list[str]) -> str:
    for f in sorted(fillers, key=len, reverse=True):
        # filler as a whole word/phrase, with an optional trailing comma
        text = re.sub(rf"(?i)(?<!\w){re.escape(f)}(?!\w),?\s*", "", text)
    return re.sub(r"\s{2,}", " ", text).strip()


def apply_replacements(text: str, replacements: dict[str, str]) -> str:
    for spoken, written in sorted(replacements.items(), key=lambda kv: len(kv[0]), reverse=True):
        # eat punctuation Whisper adds around the spoken phrase, e.g. "Hello, new line, how"
        pat = rf"(?i)[,.]?\s*(?<!\w){re.escape(spoken)}(?!\w)[,.]?\s*"
        if written in ("\n", "\n\n"):
            text = re.sub(pat, written, text)
        elif written in (".", "?", "!", ","):
            text = re.sub(pat, written + " ", text)
        else:
            text = re.sub(rf"(?i)(?<!\w){re.escape(spoken)}(?!\w)", written, text)
    text = re.sub(r"[ \t]+\n", "\n", text)
    text = re.sub(r"\n[ \t]+", "\n", text)
    return re.sub(r"[ \t]{2,}", " ", text).strip(" ")


def strip_send_phrase(text: str, phrases: list[str]) -> tuple[str, bool]:
    stripped = text.rstrip(" .!?,।")
    low = stripped.lower()
    for p in sorted(phrases, key=len, reverse=True):
        if low == p.lower():
            return "", True
        if low.endswith(" " + p.lower()) or low.endswith("," + p.lower()):
            return stripped[: -len(p)].rstrip(" ,"), True
    return text, False


def capitalize_sentences(text: str) -> str:
    def up(m):
        return m.group(1) + m.group(2).upper()
    text = re.sub(r"(^|[.!?]\s+|\n)([a-z])", up, text)
    return text


def finish(text: str) -> str:
    if text and (text[-1].isalnum() or "\u0900" <= text[-1] <= "\u097F") and text[-1] != "।":
        # Devanagari sentence ends with danda
        return text + ("।" if re.search(r"[ऀ-ॿ]$", text) else ".")
    return text


def process(raw: str, cfg: dict) -> Processed:
    text = " ".join(raw.split()) if "\n" not in raw else raw.strip()
    if is_hallucination(text):
        return Processed("")
    cleanup = cfg.get("cleanup", {})
    text, enter = strip_send_phrase(text, cfg.get("send_phrases", []))
    if cleanup.get("remove_fillers", True):
        text = remove_fillers(text, cleanup.get("fillers", []))
    text = apply_replacements(text, cfg.get("replacements", {}) or {})
    if cleanup.get("capitalize", True):
        text = capitalize_sentences(text)
    if cleanup.get("add_final_punctuation", True) and not text.endswith("\n"):
        # short chat-style prompts ("fix this bug") also get a period — set false if you dislike it
        text = finish(text)
    text = text.strip(" ")
    if not text.strip():  # keep a bare "new line", drop pure silence
        return Processed(text if "\n" in text else "", enter)
    if is_hallucination(text):
        return Processed("", enter)
    return Processed(text, enter)


def word_count(text: str) -> int:
    return len(_norm(text).split())
