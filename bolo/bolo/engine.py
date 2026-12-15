"""Speech engine for the native Mac app.

The Swift app (Bolo.app) owns the mic, hotkeys, window and pasting. It starts this process
and talks to it with one JSON object per line on stdin/stdout. Audio arrives in memory
(base64 16 kHz 16-bit PCM). It is never written to disk.

Requests → replies:
  {"id":1,"cmd":"config"}                         → {"id":1,"config":{...}}
  {"id":2,"cmd":"set","key":"language","value":"hi"} → {"id":2,"config":{...}}
  {"id":3,"cmd":"warm"}                           → {"id":3,"ok":true}
  {"id":4,"cmd":"transcribe","audio":"<b64>","mode":"hold"|"hands_free",
   "focus":{"app":"Google Chrome","title":"ChatGPT"}}
      → {"id":4,"action":"type"|"clipboard"|"ignore"|"empty","text":"…","enter":false}
"""
from __future__ import annotations

import base64
import datetime as dt
import json
import os
import queue
import sys
import threading

import numpy as np

os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")

from . import routing, textproc  # noqa: E402
from .config import HOME_DIR, Config  # noqa: E402
from .transcriber import Transcriber  # noqa: E402

_out = threading.Lock()


def send(obj: dict) -> None:
    with _out:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def log(msg: str) -> None:
    # stderr goes to ~/.bolo/bolo.log. Never log what you said.
    print(f"[engine {dt.datetime.now():%H:%M:%S}] {msg}", file=sys.stderr, flush=True)


def main() -> None:
    cfg = Config()
    tr = Transcriber()
    work: queue.Queue = queue.Queue()

    def worker():
        while True:
            req = work.get()
            rid = req.get("id")
            try:
                if req["cmd"] == "warm":
                    cfg.reload()
                    tr.load(cfg.data)
                    send({"id": rid, "ok": True, "device": tr.device_in_use, "fell_back": tr.fell_back})
                    continue
                cfg.reload()
                pcm = np.frombuffer(base64.b64decode(req.get("audio", "")), dtype="<i2")
                audio = pcm.astype(np.float32) / 32768.0
                del pcm
                raw = tr.transcribe(audio, cfg.data)
                del audio
                result = textproc.process(raw, cfg.data)
                action = routing.decide(result, req.get("mode", "hold"), req.get("focus") or {}, cfg.data)
                log(f"done: {action}, {textproc.word_count(result.text)} words")
                if cfg.get("privacy", {}).get("save_history", False) and result.text and action != "empty":
                    with open(HOME_DIR / "history.txt", "a", encoding="utf-8") as f:
                        f.write(f"[{dt.datetime.now():%Y-%m-%d %H:%M}] {result.text}\n")
                text = result.text if action in ("type", "clipboard") else ""  # ignored speech goes nowhere
                send({"id": rid, "action": action, "text": text, "enter": result.press_enter})
            except Exception as e:  # keep the engine alive whatever happens
                log(f"error: {type(e).__name__}: {e}")
                send({"id": rid, "action": "error", "error": str(e)})

    threading.Thread(target=worker, daemon=True).start()
    log("ready")
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            continue
        cmd = req.get("cmd")
        if cmd == "config":
            cfg.reload()
            send({"id": req.get("id"), "config": cfg.data})
        elif cmd == "set":
            try:
                cfg.set_and_save(str(req["key"]), req["value"])
                send({"id": req.get("id"), "config": cfg.data})
            except Exception as e:
                send({"id": req.get("id"), "error": str(e)})
        elif cmd in ("transcribe", "warm"):
            work.put(req)


if __name__ == "__main__":
    main()
