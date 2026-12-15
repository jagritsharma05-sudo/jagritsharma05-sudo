"""Speech-model storage: plain folders that survive moves and load offline."""
import os

from bolo import transcriber


def _fake_model(d):
    d.mkdir(parents=True, exist_ok=True)
    for f in ("config.json", "model.bin", "tokenizer.json", "vocabulary.txt"):
        (d / f).write_text("x")


def test_existing_plain_folder_is_used_without_network(tmp_path, monkeypatch):
    monkeypatch.setenv("BOLO_HOME", str(tmp_path))
    monkeypatch.setattr(transcriber, "_models_dir", lambda: tmp_path / "models")
    _fake_model(tmp_path / "models" / "small")

    def boom(*a, **k):
        raise AssertionError("must not touch the network/cache")

    import faster_whisper.utils
    monkeypatch.setattr(faster_whisper.utils, "download_model", boom)
    assert transcriber.ensure_model("small") == tmp_path / "models" / "small"


def test_moved_hf_cache_with_dangling_link_is_not_complete(tmp_path):
    # what the old "move" step produced: model.bin pointed into a blob store left behind
    snap = tmp_path / "models--Systran--faster-whisper-small" / "snapshots" / "abc"
    _fake_model(snap)
    (snap / "model.bin").unlink()
    os.symlink("../../blobs/missing", snap / "model.bin")
    assert not transcriber._complete(snap)


def test_reuses_copy_already_on_disk_by_copying_real_files(tmp_path, monkeypatch):
    monkeypatch.setattr(transcriber, "_models_dir", lambda: tmp_path / "models")
    src = tmp_path / "hfcache" / "snap"
    _fake_model(src)
    # model.bin as a symlink into a blob store, like Hugging Face does
    blob = tmp_path / "hfcache" / "blob"
    blob.write_text("weights")
    (src / "model.bin").unlink()
    os.symlink(blob, src / "model.bin")

    import faster_whisper.utils
    monkeypatch.setattr(faster_whisper.utils, "download_model", lambda *a, **k: str(src))
    dest = transcriber.ensure_model("small")
    assert dest == tmp_path / "models" / "small"
    assert not (dest / "model.bin").is_symlink()            # real file: survives moves
    assert (dest / "model.bin").read_text() == "weights"
    assert not (tmp_path / "models" / "small.partial").exists()


def test_cpu_fallback_when_gpu_device_fails(tmp_path, monkeypatch):
    monkeypatch.setattr(transcriber, "ensure_model", lambda name: tmp_path)
    calls = []

    class FakeModel:
        def __init__(self, path, device, compute_type):
            calls.append((device, compute_type))
            if device == "mps":
                raise ValueError("not compiled with MPS support")

    import ctranslate2
    import faster_whisper
    monkeypatch.setattr(faster_whisper, "WhisperModel", FakeModel)
    monkeypatch.setattr(ctranslate2, "get_supported_compute_types", lambda d: {"float32"})
    t = transcriber.Transcriber()
    t.load({"model": "small", "device": "mps"})
    assert calls == [("mps", "float32"), ("cpu", "int8")]
    assert t.device_in_use == "cpu" and t.fell_back


def _fake_models(monkeypatch, fail=()):
    calls = []

    class FakeModel:
        def __init__(self, path, device, compute_type):
            calls.append((device, compute_type))
            if device in fail:
                raise RuntimeError("MPS device not available")

    import ctranslate2
    import faster_whisper
    monkeypatch.setattr(faster_whisper, "WhisperModel", FakeModel)
    # what ctranslate2 4.9 reports on an M-series Mac: MPS supports float32 only
    monkeypatch.setattr(ctranslate2, "get_supported_compute_types", lambda d: {"float32"} if d == "mps" else {"int8", "float32"})
    return calls


def test_auto_uses_apple_gpu_first_on_apple_silicon(tmp_path, monkeypatch):
    monkeypatch.setattr(transcriber, "ensure_model", lambda name: tmp_path)
    monkeypatch.setattr(transcriber.Transcriber, "_apple_silicon", staticmethod(lambda: True))
    calls = _fake_models(monkeypatch)
    t = transcriber.Transcriber()
    t.load({"model": "small", "device": "auto"})
    assert calls == [("mps", "float32")]
    assert t.device_in_use == "mps" and not t.fell_back


def test_auto_falls_back_to_cpu_when_apple_gpu_unavailable(tmp_path, monkeypatch):
    monkeypatch.setattr(transcriber, "ensure_model", lambda name: tmp_path)
    monkeypatch.setattr(transcriber.Transcriber, "_apple_silicon", staticmethod(lambda: True))
    calls = _fake_models(monkeypatch, fail=("mps",))
    t = transcriber.Transcriber()
    t.load({"model": "small", "device": "auto"})
    assert calls == [("mps", "float32"), ("cpu", "int8")]
    assert t.device_in_use == "cpu" and t.fell_back


def test_auto_elsewhere_is_unchanged(tmp_path, monkeypatch):
    monkeypatch.setattr(transcriber, "ensure_model", lambda name: tmp_path)
    monkeypatch.setattr(transcriber.Transcriber, "_apple_silicon", staticmethod(lambda: False))
    calls = _fake_models(monkeypatch)
    t = transcriber.Transcriber()
    t.load({"model": "small", "device": "auto"})
    assert calls == [("auto", "int8")]
