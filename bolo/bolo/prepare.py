"""One-time setup, run by install.sh: get the speech model onto this computer and load it once.

    python -m bolo.prepare

After this, Bolo works fully offline and the first dictation doesn't wait for a download.
"""
from __future__ import annotations

import os
import shutil
import sys
import time

from .config import HOME_DIR, Config
from .transcriber import Transcriber, ensure_model, model_dir


def _clean_legacy_cache(name: str) -> None:
    """Older Bolo builds kept a Hugging Face cache in ~/.bolo/models. Once the plain copy
    exists it is a duplicate (~460 MB), so remove it. Only Bolo's own folder is touched."""
    models = HOME_DIR / "models"
    if not (model_dir(name) / "model.bin").is_file():
        return
    for p in list(models.glob("models--Systran--faster-whisper-*")) + [models / "blobs", models / ".locks"]:
        if p.exists():
            shutil.rmtree(p, ignore_errors=True)
            print(f"  removed old cache copy: {p}")


def main() -> int:
    os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
    cfg = Config()
    name = cfg.get("model", "small")
    print(f"→ Speech model '{name}': checking ~/.bolo/models …", flush=True)
    t = time.time()
    path = ensure_model(name, log=lambda m: print("  " + m, flush=True), progress=True)
    print(f"  ready at {path}")
    _clean_legacy_cache(name)
    print(f"→ Loading it once (device: {cfg.get('device', 'auto')}) …", flush=True)
    tr = Transcriber()
    tr.load(cfg.data)
    note = " (Apple GPU not available, using CPU)" if tr.fell_back else ""
    print(f"✓ Speech model loaded on {tr.device_in_use}{note} in {time.time() - t:.0f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
