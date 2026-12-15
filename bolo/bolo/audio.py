"""Microphone recording. The mic is opened ONLY while you are recording and closed right after."""
from __future__ import annotations

import threading
import time
from typing import Callable

import numpy as np

SAMPLE_RATE = 16000
BLOCK = 480  # 30 ms


class SilenceDetector:
    """Tiny energy-based voice detector with an adaptive noise floor (used to end hands-free mode)."""

    def __init__(self, silence_seconds: float, start_timeout: float):
        self.silence_seconds = silence_seconds
        self.start_timeout = start_timeout
        self.noise = None
        self.heard_speech = False
        self.last_voice = None
        self.started = None

    def feed(self, block: np.ndarray, now: float) -> bool:
        """Returns True when recording should stop."""
        if self.started is None:
            self.started = now
        rms = float(np.sqrt(np.mean(block.astype(np.float32) ** 2)) + 1e-9)
        if self.noise is None:
            self.noise = rms
        threshold = max(self.noise * 3.0, 0.01)
        if rms > threshold:
            self.heard_speech = True
            self.last_voice = now
        else:  # only learn the noise floor from quiet blocks
            self.noise = 0.95 * self.noise + 0.05 * rms
        if not self.heard_speech:
            return now - self.started > self.start_timeout
        return now - self.last_voice > self.silence_seconds


class Recorder:
    def __init__(self):
        self._chunks: list[np.ndarray] = []
        self._stream = None
        self._lock = threading.Lock()
        self.level = 0.0  # 0..1 for the UI meter
        self.recording = False

    def start(self, on_auto_stop: Callable[[], None] | None = None, hands_free: dict | None = None):
        import sounddevice as sd

        with self._lock:
            if self.recording:
                return
            self._chunks = []
            detector = None
            if hands_free is not None:
                detector = SilenceDetector(
                    float(hands_free.get("silence_seconds", 1.6)),
                    float(hands_free.get("start_timeout_seconds", 8)),
                )
            max_s = float((hands_free or {}).get("max_seconds", 300))
            t0 = time.monotonic()
            fired = threading.Event()

            def callback(indata, frames, t, status):
                block = indata[:, 0].copy()
                self._chunks.append(block)
                self.level = min(1.0, float(np.abs(block).max()) * 3)
                now = time.monotonic()
                stop = now - t0 > max_s or (detector is not None and detector.feed(block, now))
                if stop and on_auto_stop and not fired.is_set():
                    fired.set()
                    threading.Thread(target=on_auto_stop, daemon=True).start()

            self._stream = sd.InputStream(
                samplerate=SAMPLE_RATE, channels=1, dtype="float32", blocksize=BLOCK, callback=callback
            )
            self._stream.start()
            self.recording = True

    def stop(self) -> np.ndarray:
        with self._lock:
            if not self.recording:
                return np.zeros(0, dtype=np.float32)
            try:
                self._stream.stop()
                self._stream.close()
            finally:
                self._stream = None
                self.recording = False
                self.level = 0.0
            audio = np.concatenate(self._chunks) if self._chunks else np.zeros(0, dtype=np.float32)
            self._chunks = []
            return audio
