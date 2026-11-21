from __future__ import annotations

import hashlib
import json
import os
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

from .events import Reporter
from .speech import KokoroEngine


ROOT = Path(os.environ.get("EPUB_TO_M4B_HOME", Path(__file__).resolve().parents[2])).expanduser().resolve()
BUNDLED_MODELS = os.environ.get("EPUB_TO_M4B_MODELS")
MODELS_DIR = Path(BUNDLED_MODELS).resolve() if BUNDLED_MODELS else ROOT / "models"
MODEL_URLS = {
    "kokoro-v1.0.onnx": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/kokoro-v1.0.onnx",
    "voices-v1.0.bin": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/voices-v1.0.bin",
}
MINIMUM_SIZES = {"kokoro-v1.0.onnx": 100_000_000, "voices-v1.0.bin": 10_000_000}
MODEL_MANIFEST = ROOT / "models" / "verified-models.json"
SUPPORTED_VOICES = (
    "af_heart", "af_sarah", "am_adam", "am_michael",
    "bm_george", "bm_fable", "am_santa", "am_onyx", "am_fenrir",
    "am_puck", "am_echo", "am_eric", "am_liam", "bm_daniel", "bm_lewis",
    "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore",
    "af_nicole", "af_nova", "af_river", "af_sky",
    "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
)


def voice_catalog() -> list[dict[str, str]]:
    candidates = {"bm_george": "Try for measured storytelling", "bm_fable": "Try for expressive storytelling",
                  "am_santa": "Try for an older character voice", "am_onyx": "Try for a deeper character voice"}
    return [{"id": voice, "name": voice.split("_", 1)[1].title(),
             "detail": ("British" if voice.startswith("b") else "American") + " English · " +
                       ("male" if voice[1] == "m" else "female") +
                       (" · " + candidates[voice] if voice in candidates else "")}
            for voice in SUPPORTED_VOICES]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _write_json_atomic(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def _download_one(name: str, url: str, reporter: Reporter) -> Path:
    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    destination = MODELS_DIR / name
    partial = destination.with_suffix(destination.suffix + ".part")
    offset = partial.stat().st_size if partial.exists() else 0
    request = urllib.request.Request(url, headers={"User-Agent": "epub-to-m4b/0.1.0"})
    if offset:
        request.add_header("Range", f"bytes={offset}-")
    try:
        response = urllib.request.urlopen(request, timeout=60)
    except (urllib.error.URLError, TimeoutError) as error:
        raise RuntimeError(f"Could not download {name}: {error}") from error
    with response:
        status = getattr(response, "status", 200)
        if offset and status != 206:
            partial.unlink(missing_ok=True)
            offset = 0
            response.close()
            return _download_one(name, url, reporter)
        content_type = response.headers.get("Content-Type", "").lower()
        if "text/html" in content_type:
            raise RuntimeError(f"The server returned an HTML page instead of {name}.")
        remaining_length = response.headers.get("Content-Length")
        expected_total = int(remaining_length) + offset if remaining_length and remaining_length.isdigit() else None
        started = time.monotonic()
        last_reported = -1
        mode = "ab" if offset else "wb"
        with partial.open(mode) as output:
            while True:
                block = response.read(1024 * 1024)
                if not block:
                    break
                output.write(block)
                downloaded = output.tell()
                percent = int(downloaded * 100 / expected_total) if expected_total else None
                now = time.monotonic()
                if (percent is not None and percent // 5 > last_reported // 5) or now - started > 1:
                    last_reported = percent if percent is not None else last_reported
                    message = f"Downloading {name}: {percent}%" if percent is not None else f"Downloading {name}: {downloaded // 1_048_576} MB"
                    reporter.emit(
                        "progress",
                        phase="model_download",
                        file=name,
                        current=downloaded,
                        total=expected_total,
                        message=message,
                    )
                    started = now
            output.flush()
            os.fsync(output.fileno())
    actual_size = partial.stat().st_size
    if actual_size < MINIMUM_SIZES[name]:
        raise RuntimeError(f"Downloaded {name} is unexpectedly small ({actual_size:,} bytes); it may be incomplete.")
    if expected_total is not None and actual_size != expected_total:
        raise RuntimeError(f"Downloaded {name} is incomplete ({actual_size:,} of {expected_total:,} bytes).")
    os.replace(partial, destination)
    return destination


def ensure_models(reporter: Reporter) -> tuple[KokoroEngine, dict]:
    if not BUNDLED_MODELS:
        MODELS_DIR.mkdir(parents=True, exist_ok=True)
    bundled_record = json.loads((MODELS_DIR / "verified-models.json").read_text()) if BUNDLED_MODELS else None
    records: dict[str, dict] = {}
    for name, url in MODEL_URLS.items():
        destination = MODELS_DIR / name
        if not destination.exists():
            if BUNDLED_MODELS:
                raise RuntimeError(f"Bundled model {name} is missing. Reinstall BookVoiced.")
            reporter.emit("progress", phase="model_download", file=name, current=0, total=None, message=f"Downloading {name}…")
            _download_one(name, url, reporter)
        size = destination.stat().st_size
        if size < MINIMUM_SIZES[name]:
            if not BUNDLED_MODELS:
                destination.unlink(missing_ok=True)
            raise RuntimeError(f"Model file {name} failed its size check ({size:,} bytes); run models download again.")
        records[name] = {"url": url, "bytes": size, "sha256": sha256_file(destination)}
        if bundled_record and records[name]["sha256"] != bundled_record["files"][name]["sha256"]:
            raise RuntimeError(f"Bundled model {name} failed its checksum. Reinstall BookVoiced.")

    reporter.emit("progress", phase="model_verify", message="Loading the ONNX model and checking the voice data…")
    try:
        engine = KokoroEngine(MODELS_DIR / "kokoro-v1.0.onnx", MODELS_DIR / "voices-v1.0.bin")
        available = set(engine.voices())
        missing = [voice for voice in SUPPORTED_VOICES if voice not in available]
        if missing:
            raise RuntimeError(f"The downloaded voice file is missing expected English voices: {', '.join(missing)}")
        audio, rate = engine.synthesize("Model check.", "af_sarah", 1.0)
        if len(audio) == 0 or rate != engine.sample_rate:
            raise RuntimeError("The model loaded but did not produce a valid speech sample.")
    except Exception as error:
        raise RuntimeError(f"Model verification failed: {error}") from error

    manifest = {
        "model": "Kokoro ONNX kokoro-v1.0.onnx (full precision FP32)",
        "voices": "voices-v1.0.bin",
        "verified_at": datetime.now(timezone.utc).isoformat(),
        "verification": "Downloaded size and SHA-256 recorded; ONNX runtime load, voice inventory, and test synthesis passed.",
        "files": records,
        "voices_available": sorted(available),
    }
    _write_json_atomic(MODEL_MANIFEST, manifest)
    return engine, manifest


def installed_model_manifest() -> dict | None:
    if not MODEL_MANIFEST.is_file():
        return None
    return json.loads(MODEL_MANIFEST.read_text(encoding="utf-8"))
