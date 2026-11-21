"""GPU (MLX) narration checks: selection, parity with the CPU engine, fallback and a full conversion.

Run from the BookVoiced folder with the prepared runtime:
    PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_gpu.py
"""
from __future__ import annotations

import json
import os
import subprocess
import uuid
from pathlib import Path

import numpy as np

from epub_to_m4b import models, pipeline
from epub_to_m4b.epub_reader import inspect_epub
from epub_to_m4b.events import Reporter
from epub_to_m4b.speech import KokoroEngine, MlxKokoroEngine, plan_chunks

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests" / "fixtures" / "two-chapter.epub"
TEXT = (
    "At dawn, the harbour bell rang three times across the water; every vessel in the outer basin "
    "answered with a slow lantern signal. Captain Mercer checked the tide table, folded the damp chart "
    "into his coat pocket, and stepped onto the stone quay before the mist cleared."
)


class Collecting(Reporter):
    def __init__(self) -> None:
        super().__init__(json_mode=False)
        self.messages: list[str] = []

    def emit(self, event: str, **values) -> None:
        if values.get("message"):
            self.messages.append(values["message"])


def check_selection_and_parity() -> dict:
    os.environ.pop("EPUB_TO_M4B_ACCELERATOR", None)
    gpu, record = models.ensure_models(Reporter())
    assert isinstance(gpu, MlxKokoroEngine) and record["backend"] == "mlx-gpu", record.get("backend")
    os.environ["EPUB_TO_M4B_ACCELERATOR"] = "cpu"
    try:
        cpu, cpu_record = models.ensure_models(Reporter())
    finally:
        os.environ.pop("EPUB_TO_M4B_ACCELERATOR", None)
    assert isinstance(cpu, KokoroEngine) and cpu_record["backend"] == "onnx-cpu"

    results = {}
    for voice in ("af_heart", "bm_george"):
        language = "en-gb" if voice.startswith("b") else "en-us"
        gpu.language = cpu.language = language
        [chunk] = plan_chunks([TEXT], gpu)
        assert chunk.phonemes == cpu.phonemize(chunk.text), "Both engines must speak identical phonemes."
        gpu_audio, gpu_rate = gpu.synthesize(chunk.text, voice, 1.0, phonemes=chunk.phonemes)
        cpu_audio, cpu_rate = cpu.synthesize(chunk.text, voice, 1.0, phonemes=chunk.phonemes)
        assert gpu_rate == cpu_rate == 24000
        assert np.isfinite(gpu_audio).all() and np.abs(gpu_audio).max() > 0.05
        ratio = len(gpu_audio) / len(cpu_audio)
        # Same weights and phonemes: durations differ only by Kokoro's run-to-run variation.
        assert 0.9 < ratio < 1.1, ratio
        gpu_rms = float(np.sqrt(np.mean(gpu_audio ** 2)))
        cpu_rms = float(np.sqrt(np.mean(cpu_audio ** 2)))
        assert 0.7 < gpu_rms / cpu_rms < 1.4, (gpu_rms, cpu_rms)
        results[voice] = {"duration_ratio": round(ratio, 3), "loudness_ratio": round(gpu_rms / cpu_rms, 3)}
    gpu.close()
    return results


def check_fallback() -> dict:
    reporter = Collecting()
    engine, _ = models.ensure_models(reporter)
    assert engine.active_backend == "mlx-gpu"

    def broken(*_args, **_kwargs):
        raise RuntimeError("simulated GPU failure")

    engine._gpu_synthesize = broken
    audio, rate = engine.synthesize(TEXT, "af_heart", 1.0)
    assert engine.active_backend == "onnx-cpu" and rate == 24000 and len(audio) > 0
    engine.synthesize("A second sentence after the fallback.", "af_heart", 1.0)
    notices = [m for m in reporter.messages if "continuing on the CPU" in m]
    assert len(notices) == 1, reporter.messages
    engine.close()
    return {"fallback_backend": engine.active_backend, "notices": len(notices)}


def check_conversion(work: Path) -> dict:
    if not FIXTURE.is_file():
        subprocess.run([os.sys.executable, str(ROOT / "tests" / "create_two_chapter_epub.py")], check=True)
    pipeline.ROOT = work
    output = work / "two-chapter-gpu.m4b"
    result = pipeline.convert_book(inspect_epub(FIXTURE), output, "af_heart", 1.0, False, Reporter())
    manifest = json.loads(Path(result["manifest"]).read_text(encoding="utf-8"))
    assert manifest["state"] == "verified" and manifest["engine"] == "mlx-gpu", manifest.get("engine")
    engines = {chunk["engine"] for chunk in manifest["chunks"].values()}
    assert engines == {"mlx-gpu"}, engines
    return {"chunks": len(manifest["chunks"]), "duration_seconds": manifest["verified_duration_seconds"],
            "chapters": len(manifest["chapter_timing"])}


def main() -> int:
    work = ROOT / "build" / f"gpu-check-{uuid.uuid4().hex[:8]}"
    work.mkdir(parents=True, exist_ok=True)
    report = {
        "selection_and_parity": check_selection_and_parity(),
        "fallback": check_fallback(),
        "conversion": check_conversion(work),
    }
    print(json.dumps({"status": "passed", **report}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
