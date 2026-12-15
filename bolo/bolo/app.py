"""Bolo's brain: connects hotkeys, mic, Whisper, the smart filter and the floating button."""
from __future__ import annotations

import argparse
import datetime as dt
import queue
import sys
import threading
import time

from . import __version__, focus, sounds, textproc
from .config import HOME_DIR, Config

IDLE, LISTENING, THINKING = "idle", "listening", "thinking"


class Bolo:
    def __init__(self, cfg: Config):
        from .audio import Recorder
        from .transcriber import Transcriber

        self.cfg = cfg
        self.recorder = Recorder()
        self.transcriber = Transcriber()
        self.state = IDLE
        self.mode = None          # "hold" | "hands_free"
        self.focus_token = None   # window to return to (when the floating button was clicked)
        self.focus_info = None
        self.events: queue.Queue = queue.Queue()   # (kind, payload) for the UI
        self._lock = threading.RLock()

    # -- UI feedback -------------------------------------------------------
    def emit(self, kind: str, payload=None):
        self.events.put((kind, payload))
        if kind == "status":
            print(f"[bolo] {payload}")

    def _sound(self, kind):
        if self.cfg.get("ui", {}).get("sounds", True):
            sounds.play(kind)

    # -- control -----------------------------------------------------------
    def start(self, mode: str, focus_token=None):
        with self._lock:
            if self.state != IDLE:
                return
            self.cfg.reload()
            self.mode = mode
            self.focus_token = focus_token
            self.focus_info = focus.frontmost()
            hf = self.cfg.get("hands_free", {}) if mode == "hands_free" else None
            if hf is None:
                hf = {"max_seconds": self.cfg.get("hands_free", {}).get("max_seconds", 120),
                      "start_timeout_seconds": 1e9, "silence_seconds": 1e9}
            try:
                self.recorder.start(on_auto_stop=self.finish, hands_free=hf)
            except Exception as e:
                self.emit("status", f"Microphone error: {e}")
                self._sound("error")
                return
            self.state = LISTENING
            self._sound("start")
            self.emit("state", (LISTENING, mode))
        # warm the model up in the background while you speak
        threading.Thread(target=self.transcriber.load, args=(self.cfg.data,), daemon=True).start()

    def toggle_hands_free(self, focus_token=None):
        if self.state == LISTENING:
            self.finish()
        elif self.state == IDLE:
            self.start("hands_free", focus_token)

    def cancel(self, reason: str = "Cancelled"):
        with self._lock:
            if self.state != LISTENING:
                return
            self.recorder.stop()
            self.state = IDLE
            self.emit("state", (IDLE, None))
            if reason:
                self.emit("status", reason)

    def on_other_key(self):
        if self.state == LISTENING and self.mode == "hands_free" and self.cfg.get("cancel_on_typing", True):
            self.cancel("You started typing — stopped listening")

    def finish(self):
        with self._lock:
            if self.state != LISTENING:
                return
            audio = self.recorder.stop()
            self.state = THINKING
            self._sound("stop")
            self.emit("state", (THINKING, self.mode))
        threading.Thread(target=self._process, args=(audio,), daemon=True).start()

    # -- pipeline ----------------------------------------------------------
    def _process(self, audio):
        cfg = self.cfg.data
        try:
            raw = self.transcriber.transcribe(audio, cfg)
            result = textproc.process(raw, cfg)
            self._route(result, cfg)
        except Exception as e:
            self.emit("status", f"Error: {e}")
            self._sound("error")
        finally:
            with self._lock:
                self.state = IDLE
            self.emit("state", (IDLE, None))

    def _route(self, result: textproc.Processed, cfg: dict):
        from . import output

        if not result.text and not result.press_enter:
            self.emit("status", "Didn't catch anything")
            return
        sf = cfg.get("smart_filter", {})
        info = self.focus_info or {}
        writing = True
        if self.mode == "hands_free" and sf.get("enabled", True):
            writing = focus.matches(info, sf.get("write_into", []))
            if textproc.word_count(result.text) < int(sf.get("ignore_if_shorter_than_words", 1)):
                writing = False
        where = focus.describe(info)
        if writing or sf.get("elsewhere", "ignore") == "type":
            focus.restore(self.focus_token)
            time.sleep(0.15 if self.focus_token else 0)
            output.deliver(result.text, result.press_enter, cfg)
            self.emit("status", f"Typed into {where}: {result.text[:60]!r}")
            self.emit("typed", result.text)
        elif sf.get("elsewhere") == "clipboard":
            output.to_clipboard(result.text)
            self.emit("status", f"Not a writing app ({where}) — copied to clipboard only")
        else:
            self.emit("status", f"Ignored: you were just talking ({where})")
        if cfg.get("privacy", {}).get("save_history", False) and result.text:
            HOME_DIR.mkdir(exist_ok=True)
            with open(HOME_DIR / "history.txt", "a", encoding="utf-8") as f:
                f.write(f"[{dt.datetime.now():%Y-%m-%d %H:%M}] ({where}) {result.text}\n")


def main(argv=None):
    p = argparse.ArgumentParser(prog="bolo", description="Bolo — private voice dictation (English/Hindi/Hinglish)")
    p.add_argument("--no-ui", action="store_true", help="run without the floating button (hotkeys only)")
    p.add_argument("--transcribe", metavar="AUDIO_FILE", help="transcribe a file and print the cleaned text, then exit")
    p.add_argument("--version", action="version", version=f"bolo {__version__}")
    args = p.parse_args(argv)

    cfg = Config()
    if args.transcribe:
        from .transcriber import Transcriber, load_audio_file

        raw = Transcriber().transcribe(load_audio_file(args.transcribe), cfg.data)
        print(textproc.process(raw, cfg.data).text)
        return

    from .hotkeys import Hotkeys

    bolo = Bolo(cfg)
    hk = Hotkeys(
        get_cfg=lambda: cfg.data,
        on_hold_start=lambda: bolo.start("hold"),
        on_hold_end=bolo.finish,
        on_tap=lambda: (bolo.cancel("") if bolo.mode == "hold" else None, bolo.toggle_hands_free()),
        on_hands_free=bolo.toggle_hands_free,
        on_cancel=bolo.cancel,
        on_other_key=bolo.on_other_key,
    )
    hk.start()
    hk_desc = cfg.get("hotkeys", {})
    print(f"[bolo] ready. Hold {hk_desc.get('hold_to_talk')} to talk, tap it (or {hk_desc.get('hands_free')}) "
          f"for hands-free. Settings: {cfg.path}")
    threading.Thread(target=bolo.transcriber.load, args=(cfg.data,), daemon=True).start()

    if args.no_ui or not cfg.get("ui", {}).get("show_pill", True):
        try:
            while True:
                time.sleep(3600)
        except KeyboardInterrupt:
            sys.exit(0)
    else:
        from .ui import Pill

        Pill(bolo).run()
