"""Local speech-to-text with faster-whisper, tuned for English / Hindi / Hinglish."""
from __future__ import annotations

import platform
import sys
import threading

import numpy as np

SAMPLE_RATE = 16000

# Priming Whisper with a sample of the style we want is the most reliable way to get
# Roman-script Hinglish instead of Devanagari or an English translation.
HINGLISH_PROMPT = (
    "Haan bhai, kal meeting hai toh please mujhe remind kar dena. "
    "Yeh code fix karo aur ek proper prompt likho, thik hai? Let's do it."
)
HINDI_PROMPT = "नमस्ते, आज हम काम की बात करेंगे। कृपया इसे सही से लिखें।"
ENGLISH_PROMPT = ""  # an English prompt can leak into the output on unclear audio


MODEL_FILES = ("config.json", "model.bin", "tokenizer.json")


def _models_dir():
    from .config import HOME_DIR

    return HOME_DIR / "models"


def model_dir(name: str):
    """Plain folder with real files (no Hugging Face cache symlinks), e.g. ~/.bolo/models/small."""
    return _models_dir() / name.replace("/", "--")


def _complete(d) -> bool:
    return all((d / f).is_file() for f in MODEL_FILES) and any(d.glob("vocabulary.*"))


def ensure_model(name: str, log=lambda m: print(m, file=sys.stderr, flush=True), progress: bool = False):
    """Return a local folder holding the model, downloading it at most once.

    Models are stored as plain files so they can be found offline and never break when moved.
    (A Hugging Face cache folder can't simply be moved: newer huggingface_hub keeps the big
    model.bin in a shared blob store outside the folder, linked by a relative symlink.)
    """
    import os
    import shutil
    from pathlib import Path

    if os.path.isdir(name):  # a path to a model folder was given in config.yaml
        return Path(name)
    dest = model_dir(name)
    if _complete(dest):
        return dest
    from faster_whisper.utils import download_model

    tmp = dest.with_name(dest.name + ".partial")
    shutil.rmtree(tmp, ignore_errors=True)
    # 1) reuse a copy that is already on this computer (older Bolo or Hugging Face cache): no network
    for cache in (str(_models_dir()), None):
        try:
            src = Path(download_model(name, local_files_only=True, cache_dir=cache))
        except Exception:
            continue
        if _complete(src):
            log(f"Copying speech model '{name}' already on this computer into {dest}…")
            shutil.copytree(src, tmp, symlinks=False)  # follow links, copy real files
            break
    else:
        # 2) one-time download straight into a plain folder
        log(f"Downloading speech model '{name}' (one time only, small ≈ 460 MB)…")
        if progress:
            # same files faster-whisper would fetch, but with a visible progress bar
            import huggingface_hub
            from faster_whisper.utils import _MODELS

            huggingface_hub.snapshot_download(
                name if "/" in name else _MODELS[name], local_dir=str(tmp),
                allow_patterns=["config.json", "preprocessor_config.json", "model.bin",
                                "tokenizer.json", "vocabulary.*"])
        else:
            download_model(name, output_dir=str(tmp))
    if not _complete(tmp):
        raise RuntimeError(f"speech model '{name}' is incomplete after download; try again")
    shutil.rmtree(dest, ignore_errors=True)
    tmp.rename(dest)
    return dest


class Transcriber:
    def __init__(self):
        self._model = None
        self._key = None
        self._lock = threading.Lock()
        self.device_in_use = None   # what actually runs: "mps", "cpu", …
        self.fell_back = False      # True when the chosen device failed and we use the CPU

    @staticmethod
    def _compute_for(device: str, compute: str) -> str:
        if compute != "auto":
            return compute
        if device in ("auto", "cpu"):
            return "int8"
        # GPUs: half precision where the backend supports it. Apple's MPS backend only does float32.
        try:
            import ctranslate2

            types = ctranslate2.get_supported_compute_types(device)
        except Exception:
            types = set()
        for c in ("float16", "float32"):
            if c in types:
                return c
        return "float32"

    @staticmethod
    def _apple_silicon() -> bool:
        return sys.platform == "darwin" and platform.machine() == "arm64"

    @staticmethod
    def _actual(device: str) -> str:
        if device != "auto":
            return device
        try:
            import ctranslate2

            return "cuda" if ctranslate2.get_cuda_device_count() > 0 else "cpu"
        except Exception:
            return "cpu"

    def _candidates(self, device: str) -> list:
        """Devices to try, in order. "auto" on Apple Silicon means the Apple GPU (MPS) first."""
        if device == "auto" and self._apple_silicon():
            return ["mps", "cpu"]
        return [device] if device == "cpu" else [device, "cpu"]

    def load(self, cfg: dict):
        key = (cfg.get("model", "small"), str(cfg.get("device", "auto")).lower(), cfg.get("compute_type", "auto"))
        with self._lock:
            if self._model is not None and self._key == key:
                return self._model
            from faster_whisper import WhisperModel  # heavy import, do it lazily

            name, device, compute = key
            path = str(ensure_model(name))  # loading from a folder never goes online
            tries = self._candidates(device)
            for i, dev in enumerate(tries):
                last = i == len(tries) - 1
                try:
                    if dev == "cpu" and i > 0:  # fallback: always the safe CPU setting
                        self._model = WhisperModel(path, device="cpu", compute_type="int8")
                    else:
                        self._model = WhisperModel(path, device=dev, compute_type=self._compute_for(dev, compute))
                    self.device_in_use, self.fell_back = self._actual(dev), i > 0
                    break
                except Exception as e:  # e.g. MPS not available on this Mac: fall back to the CPU
                    if last:
                        raise
                    print(f"[bolo] device '{dev}' failed ({type(e).__name__}: {e}); trying {tries[i + 1]}", file=sys.stderr)
            self._key = key
            return self._model

    def _use_cpu(self, cfg: dict):
        """Called when the GPU loaded but failed while transcribing."""
        from faster_whisper import WhisperModel

        with self._lock:
            self._model = WhisperModel(str(ensure_model(cfg.get("model", "small"))), device="cpu", compute_type="int8")
            self.device_in_use, self.fell_back = "cpu", True
            return self._model

    # -- language choice ---------------------------------------------------
    def _detect_en_or_hi(self, model, audio: np.ndarray) -> str:
        """Whisper's detector, but restricted to the languages you actually speak.
        Hindi is also picked for Urdu/Punjabi/Marathi guesses (common Hinglish confusions)."""
        try:
            _, _, probs = model.detect_language(audio[: SAMPLE_RATE * 30])
            p = dict(probs)
        except Exception:
            return "en"
        en = p.get("en", 0.0)
        hi = sum(p.get(k, 0.0) for k in ("hi", "ur", "pa", "mr", "ne"))
        return "hi" if hi > en else "en"

    def plan(self, model, audio: np.ndarray, cfg: dict) -> tuple[str | None, str]:
        """Return (whisper_language, prompt)."""
        lang = str(cfg.get("language", "auto")).lower()
        script = str(cfg.get("hindi_script", "roman")).lower()
        if lang in ("auto", "hi") and script == "roman":
            # English, Hindi and the mix all come out in Roman letters: one decoding pass handles all
            # three, so no (error-prone) language guess is needed.
            lang = "hinglish"
        elif lang == "auto":
            lang = self._detect_en_or_hi(model, audio)
        if lang == "hinglish":
            # Decoding as "en" + Hinglish prompt keeps Roman letters and does NOT translate.
            return "en", HINGLISH_PROMPT
        if lang == "hi":
            return "hi", HINDI_PROMPT
        return "en", ENGLISH_PROMPT

    def transcribe(self, audio: np.ndarray, cfg: dict) -> str:
        if audio is None or len(audio) < SAMPLE_RATE * 0.3:
            return ""
        model = self.load(cfg)
        try:
            return self._run(model, audio, cfg)
        except Exception as e:
            if self.device_in_use == "cpu":
                raise
            print(f"[bolo] {self.device_in_use} failed while transcribing ({e}); retrying on cpu", file=sys.stderr)
            return self._run(self._use_cpu(cfg), audio, cfg)

    def _run(self, model, audio: np.ndarray, cfg: dict) -> str:
        language, prompt = self.plan(model, audio, cfg)
        vocab = cfg.get("vocabulary") or []
        if vocab:
            prompt = (prompt + " " + ", ".join(map(str, vocab)) + ".").strip()
        segments, _info = model.transcribe(
            audio,
            language=language,
            task="transcribe",
            initial_prompt=prompt or None,
            beam_size=5,
            vad_filter=True,  # Silero VAD: skips silence, kills most hallucinations
            vad_parameters={"min_silence_duration_ms": 500},
            condition_on_previous_text=False,
            no_speech_threshold=0.6,
        )
        text = " ".join(s.text.strip() for s in segments if s.no_speech_prob < 0.8).strip()
        # On near-silence Whisper may just repeat its prompt back: never type that.
        if text and text.lower().strip(" .") in prompt.lower():
            return ""
        return text


def load_audio_file(path: str) -> np.ndarray:
    """Read any audio file as 16 kHz mono float32 (uses ffmpeg if installed, else plain WAV)."""
    import shutil
    import subprocess

    if shutil.which("ffmpeg"):
        raw = subprocess.run(
            ["ffmpeg", "-nostdin", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "1",
             "-ar", str(SAMPLE_RATE), "-"], capture_output=True, check=True).stdout
        return np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0
    import wave

    with wave.open(path) as w:
        if w.getframerate() != SAMPLE_RATE or w.getnchannels() != 1 or w.getsampwidth() != 2:
            raise ValueError("install ffmpeg, or give a 16 kHz mono 16-bit WAV")
        return np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768.0
