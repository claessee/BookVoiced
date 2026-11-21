# BookVoiced narration engine

The Python engine BookVoiced runs as its sandboxed helper: EPUB/text extraction,
Kokoro speech synthesis, chunk recovery, chaptered M4B packaging with FFmpeg,
and full audio verification. It is part of this repository; nothing outside the
BookVoiced folder is needed to build the app.

## Speech backends

One copy of the full-precision Kokoro v1.0 weights, run by Apple MLX —
`KokoroEngine` in `speech.py`, model code in `src/epub_to_m4b/mlx_kokoro/`
(adapted from mlx-audio 0.6.7, MIT):

- **GPU (default):** the Metal GPU, about 24–33× real time on an M4 Pro while using
  under one CPU core.
- **CPU (fallback):** the same model and weights on MLX's CPU device, about 5–6×
  real time on an M4 Pro. MLX's own CPU convolutions are about 100× slower than
  BLAS for Kokoro's vocoder, so `mlx_kokoro/convolution.py` computes them as matrix
  multiplies on the CPU (equal to MLX's results to float32 rounding).

All MLX work runs on one owner thread; two pipeline workers overlap it with saving
chunks. Phonemes come from `kokoro_text.py` (eSpeak NG through phonemizer) and each
chunk gets the same edge trim (`trim.py`); both are adapted from kokoro-onnx 0.6.1
(MIT, see `src/epub_to_m4b/KOKORO-ONNX-LICENSE`), so phonemes are identical to the
earlier ONNX engine's (`tests/phonemes-reference.json` records them).

`ensure_models` loads the GPU engine and speaks a test sentence; if anything fails
it loads the CPU engine. If the GPU fails mid-book, the failing chunk and the rest
are spoken on the CPU and one progress notice is emitted; MLX's default device is
process-wide, so the switch lasts for the process. Each manifest records `engine`
(`mlx-gpu` or `mlx-cpu`) and each chunk the backend that spoke it.
`EPUB_TO_M4B_ACCELERATOR=cpu` or `=gpu` forces a device (`gpu` fails rather than
falling back). Jobs keep the identity `kokoro-v1.0-fp32` with the original model
hash (`MODEL_IDENTITY_SHA256` in `models.py`), so jobs interrupted under earlier
ONNX builds resume. GPU and CPU audio match in duration and loudness.

## Layout

- `src/epub_to_m4b/`: the engine package (`cli.py` is the helper's command line).
- `tests/`: fixture generator, interrupt/resume check (`verify_resume.py`), parallel,
  cancellation, phoneme-reference and GPU/CPU benchmark suite (`verify_parallel.py`)
  and GPU/CPU parity, fallback and convolution checks (`verify_gpu.py`).
- `models/`: model files, too large for Git, local and git-ignored:
  `kokoro-v1_0-mlx.safetensors` (327,115,152 bytes), `kokoro-v1_0-mlx-config.json`
  and `voices-v1.0.bin` (28,214,398 bytes).
  `verified-models.json` is tracked and records their download URLs, sizes and
  SHA-256; the build copies all of them into the app.
- `pyproject.toml`, `requirements.lock`: pinned Python dependencies.

The build reads this folder through the `BOOKVOICED_BACKEND_ROOT` build setting,
which defaults to `$(SRCROOT)/Engine`. `scripts/build-engine.sh` freezes the
package (with MLX's macOS 15 build) into `BookVoicedEngine.app`;
`scripts/verify-frozen-sources.py` confirms the frozen engine matches this source.

At run time the app sets `EPUB_TO_M4B_HOME` (its sandbox container),
`EPUB_TO_M4B_MODELS` and `EPUB_TO_M4B_BIN` (bundled models and FFmpeg), so the
installed app never reads this folder.

## Checks

From the BookVoiced folder with the prepared runtime:

```sh
build/portable/python/bin/python3 Engine/tests/create_two_chapter_epub.py
PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_resume.py
PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_gpu.py
PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_parallel.py
EPUB_TO_M4B_ACCELERATOR=cpu PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_parallel.py
```

Licence: AGPL-3.0-or-later, as for the rest of BookVoiced (see `../LICENSE`).
Third-party components keep their own licences: model weights Apache-2.0; MLX and
the adapted mlx-audio code MIT (see `src/epub_to_m4b/mlx_kokoro/LICENSE`); the adapted
kokoro-onnx code MIT (see `src/epub_to_m4b/KOKORO-ONNX-LICENSE`), with `trim.py` from
librosa (ISC, in the file).
