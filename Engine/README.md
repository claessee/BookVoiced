# BookVoiced narration engine

The Python engine BookVoiced runs as its sandboxed helper: EPUB/text extraction,
Kokoro ONNX speech synthesis, chunk recovery, chaptered M4B packaging with FFmpeg,
and full audio verification. It is part of this repository; nothing outside the
BookVoiced folder is needed to build the app.

- `src/epub_to_m4b/`: the engine package (`cli.py` is the helper's command line).
- `tests/`: two-chapter fixture generator and the interrupt/resume check.
- `models/`: Kokoro model weights. `kokoro-v1.0.onnx` (325,505,369 bytes) and
  `voices-v1.0.bin` (28,214,398 bytes) are too large for Git and stay local and
  git-ignored. `verified-models.json` is tracked and records their download URLs,
  sizes and SHA-256; the build copies all three into the app.
- `pyproject.toml`, `requirements.lock`: pinned Python dependencies.

The build reads this folder through the `BOOKVOICED_BACKEND_ROOT` build setting,
which defaults to `$(SRCROOT)/Engine`. `scripts/build-engine.sh` freezes the
package into `BookVoicedEngine.app`; `scripts/verify-frozen-sources.py` confirms
the frozen engine matches this source.

At run time the app sets `EPUB_TO_M4B_HOME` (its sandbox container),
`EPUB_TO_M4B_MODELS` and `EPUB_TO_M4B_BIN` (bundled models and FFmpeg), so the
installed app never reads this folder.

Run the resume check from the BookVoiced folder with the prepared runtime:

```sh
build/portable/python/bin/python3 Engine/tests/create_two_chapter_epub.py
PYTHONPATH=Engine/src build/portable/python/bin/python3 Engine/tests/verify_resume.py
```

Licence: AGPL-3.0-or-later, as for the rest of BookVoiced (see `../LICENSE`).
Third-party components and the model weights (Apache-2.0) keep their own licences.
