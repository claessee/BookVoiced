"""MLX narration checks: GPU selection, parity with the CPU fallback, fallback, CPU convolutions and a full conversion.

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
from epub_to_m4b.speech import KokoroEngine, plan_chunks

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
    assert isinstance(gpu, KokoroEngine) and record["backend"] == "mlx-gpu", record.get("backend")
    spoken = {}
    for voice in ("af_heart", "bm_george"):
        gpu.language = "en-gb" if voice.startswith("b") else "en-us"
        [chunk] = plan_chunks([TEXT], gpu)
        spoken[voice] = (chunk, gpu.synthesize(chunk.text, voice, 1.0, phonemes=chunk.phonemes))
    gpu.close()

    # MLX's default device is process-wide, so the CPU engine is loaded only after the GPU work.
    os.environ["EPUB_TO_M4B_ACCELERATOR"] = "cpu"
    try:
        cpu, cpu_record = models.ensure_models(Reporter())
    finally:
        os.environ.pop("EPUB_TO_M4B_ACCELERATOR", None)
    assert cpu_record["backend"] == "mlx-cpu" and cpu.active_backend == "mlx-cpu"

    results = {}
    for voice, (chunk, (gpu_audio, gpu_rate)) in spoken.items():
        cpu.language = "en-gb" if voice.startswith("b") else "en-us"
        assert chunk.phonemes == cpu.phonemize(chunk.text), "Both devices must speak identical phonemes."
        cpu_audio, cpu_rate = cpu.synthesize(chunk.text, voice, 1.0, phonemes=chunk.phonemes)
        assert gpu_rate == cpu_rate == 24000
        assert np.isfinite(gpu_audio).all() and np.abs(gpu_audio).max() > 0.05
        ratio = len(gpu_audio) / len(cpu_audio)
        # Same weights, model code and phonemes: durations agree; only Kokoro's noise source varies.
        assert 0.97 < ratio < 1.03, ratio
        gpu_rms = float(np.sqrt(np.mean(gpu_audio ** 2)))
        cpu_rms = float(np.sqrt(np.mean(cpu_audio ** 2)))
        assert 0.9 < gpu_rms / cpu_rms < 1.1, (gpu_rms, cpu_rms)
        length = min(len(gpu_audio), len(cpu_audio))
        correlation = float(np.corrcoef(gpu_audio[:length], cpu_audio[:length])[0, 1])
        results[voice] = {"duration_ratio": round(ratio, 3), "loudness_ratio": round(gpu_rms / cpu_rms, 3),
                          "correlation": round(correlation, 3)}
    cpu.close()
    return results


def check_fallback() -> dict:
    reporter = Collecting()
    engine, _ = models.ensure_models(reporter)
    assert engine.active_backend == "mlx-gpu"
    run_model = engine._run_model

    def broken_on_gpu(*args, **kwargs):
        if engine.active_backend == "mlx-gpu":
            raise RuntimeError("simulated GPU failure")
        return run_model(*args, **kwargs)

    engine._run_model = broken_on_gpu
    audio, rate = engine.synthesize(TEXT, "af_heart", 1.0)
    assert engine.active_backend == "mlx-cpu" and rate == 24000 and len(audio) > 0
    engine.synthesize("A second sentence after the fallback.", "af_heart", 1.0)
    notices = [m for m in reporter.messages if "continuing on the CPU" in m]
    assert len(notices) == 1, reporter.messages
    engine.close()
    return {"fallback_backend": engine.active_backend, "notices": len(notices)}


def check_recurrent_states() -> None:
    """Compare every hidden output and both final cells with a direct recurrence."""
    import mlx.core as mx

    from epub_to_m4b.mlx_kokoro.modules import LSTM

    rng = np.random.default_rng(42)
    x = mx.array(rng.standard_normal((1, 13, 8)).astype(np.float32))
    for device in (mx.gpu, mx.cpu):
        with mx.stream(device):
            layer = LSTM(8, 4)
            output, states = layer(x)
            for direction, name in enumerate(("forward", "backward")):
                wx, wh, bi, bh = (np.asarray(getattr(layer, f"{key}_{name}"))
                                  for key in ("Wx", "Wh", "bias_ih", "bias_hh"))
                h = c = np.zeros((1, 4), dtype=np.float32)
                indices = range(x.shape[1])
                values = np.asarray(x)
                for t in (reversed(indices) if direction else indices):
                    gates = values[:, t] @ wx.T + bi + h @ wh.T + bh
                    i, f, g, o = np.split(gates, 4, axis=-1)
                    c = c / (1 + np.exp(-f)) + np.tanh(g) / (1 + np.exp(-i))
                    h = np.tanh(c) / (1 + np.exp(-o))
                    actual = np.asarray(output)[:, t, direction * 4:(direction + 1) * 4]
                    np.testing.assert_allclose(actual, h, atol=1e-6)
                for actual, expected in zip(states[direction], (h, c)):
                    np.testing.assert_allclose(np.asarray(actual), expected, atol=1e-6)


def check_cpu_convolutions() -> dict:
    """The CPU matrix-multiply convolutions equal MLX's own, for the model's layer shapes."""
    import mlx.core as mx

    from epub_to_m4b.mlx_kokoro.convolution import conv1d, conv_transpose1d

    rng = np.random.default_rng(7)

    def arrays(length, in_channels, out_channels, kernel):
        return (mx.array(rng.standard_normal((1, length, in_channels)).astype(np.float32)),
                mx.array(rng.standard_normal((out_channels, kernel, in_channels)).astype(np.float32)))

    worst = 0.0
    with mx.stream(mx.cpu):
        for length, cin, cout, kernel, stride, padding, dilation in (
                (126, 512, 512, 5, 1, 2, 1), (281, 1090, 1024, 3, 1, 1, 1), (281, 514, 1024, 1, 1, 0, 1),
                (900, 128, 128, 11, 1, 25, 5), (900, 128, 22, 7, 1, 3, 1), (600, 22, 256, 12, 6, 3, 1),
                (562, 1, 1, 3, 2, 1, 1), (40, 64, 64, 3, 1, 3, 3)):
            x, w = arrays(length, cin, cout, kernel)
            expected = mx.conv1d(x, w, stride=stride, padding=padding, dilation=dilation)
            actual = conv1d(x, w, stride=stride, padding=padding, dilation=dilation)
            assert actual.shape == expected.shape, (actual.shape, expected.shape)
            worst = max(worst, float(mx.abs(actual - expected).max() / mx.abs(expected).max()))
        for length, cin, cout, kernel, stride, padding in (
                (56, 512, 256, 20, 10, 5), (60, 256, 128, 12, 6, 3), (10, 4, 3, 3, 2, 1), (10, 4, 3, 5, 2, 0)):
            x, w = arrays(length, cin, cout, kernel)
            expected = mx.conv_transpose1d(x, w, stride=stride, padding=padding)
            actual = conv_transpose1d(x, w, stride=stride, padding=padding)
            assert actual.shape == expected.shape, (actual.shape, expected.shape)
            worst = max(worst, float(mx.abs(actual - expected).max() / mx.abs(expected).max()))
    assert worst < 1e-4, worst
    return {"worst_relative_error": worst}


def check_conversion(work: Path) -> dict:
    if not FIXTURE.is_file():
        subprocess.run([os.sys.executable, str(ROOT / "tests" / "create_two_chapter_epub.py")], check=True)
    pipeline.ROOT = work
    output = work / "two-chapter-gpu.m4b"
    result = pipeline.convert_book(inspect_epub(FIXTURE), output, "af_heart", 1.0, False, Reporter())
    manifest = json.loads(Path(result["manifest"]).read_text(encoding="utf-8"))
    assert manifest["state"] == "verified" and manifest["engine"] == "mlx-gpu", manifest.get("engine")
    # Jobs interrupted under the earlier ONNX builds keep the same identity and resume.
    assert manifest["identity"]["model_sha256"] == "beb0d1848dee9a49da392cc3df26958d46cfa35d321edf434f52949153f0df3a"
    engines = {chunk["engine"] for chunk in manifest["chunks"].values()}
    assert engines == {"mlx-gpu"}, engines
    return {"chunks": len(manifest["chunks"]), "duration_seconds": manifest["verified_duration_seconds"],
            "chapters": len(manifest["chapter_timing"])}


def main() -> int:
    work = ROOT / "build" / f"gpu-check-{uuid.uuid4().hex[:8]}"
    work.mkdir(parents=True, exist_ok=True)
    check_recurrent_states()
    report = {
        "selection_and_parity": check_selection_and_parity(),
        "fallback": check_fallback(),
        "conversion": check_conversion(work),
        "cpu_convolutions": check_cpu_convolutions(),
    }
    print(json.dumps({"status": "passed", **report}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
