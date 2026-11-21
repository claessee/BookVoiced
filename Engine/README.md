# BookVoiced narration engine

The Python engine BookVoiced runs as its sandboxed helper: EPUB/text extraction,
Kokoro speech synthesis, chunk recovery, chaptered M4B packaging with FFmpeg,
and full audio verification. It is part of this repository; nothing outside the
BookVoiced folder is needed to build the app.

## Speech backends

- **GPU (default): Apple MLX** — `MlxKokoroEngine` in `speech.py`, model code in
  `src/epub_to_m4b/mlx_kokoro/` (adapted from mlx-audio 0.6.7, MIT). Full-precision
  Kokoro v1.0 weights on the Metal GPU, about 24× real time on an M4 Pro while using
  under one CPU core. Two pipeline workers overlap GPU work with saving chunks.
- **CPU (fallback): ONNX Runtime** — `KokoroEngine`, chunks in parallel across the
  performance cores (about 11–13× real time on an M4 Pro).

Both backends speak the same eSpeak phonemes with the same voice styles and edge
trimming, and both use the job identity `kokoro-v1.0-fp32`, so an interrupted job
resumes on either one. `ensure_models` loads the GPU engine and speaks a test
sentence; if anything fails it uses the CPU. If the GPU fails mid-book, the failing
chunk and the rest are spoken on the CPU and one progress notice is emitted. Each
manifest records `engine`, and each chunk records the backend that spoke it.
`EPUB_TO_M4B_ACCELERATOR=cpu` or `=gpu` forces a backend (`gpu` fails rather than
falling back). Known difference: GPU audio is about 1.4 dB quieter than ONNX audio
(constant across chunks; from the two exports' waveform reconstruction).

## Layout

- `src/epub_to_m4b/`: the engine package (`cli.py` is the helper's command line).
- `tests/`: fixture generator, interrupt/resume check (`verify_resume.py`), parallel
  and cancellation suite (`verify_parallel.py`) and GPU checks (`verify_gpu.py`).
- `models/`: model files, too large for Git, local and git-ignored:
  `kokoro-v1.0.onnx` (325,505,369 bytes), `voices-v1.0.bin` (28,214,398 bytes),
  `kokoro-v1_0-mlx.safetensors` (327,115,152 bytes) and `kokoro-v1_0-mlx-config.json`.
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
the adapted mlx-audio code MIT (see `src/epub_to_m4b/mlx_kokoro/LICENSE`).
