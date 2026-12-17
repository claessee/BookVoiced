# BookVoiced 1.1.0

**Turn books and text into audiobooks on your Mac. Free, open source and fully offline.**

BookVoiced turns DRM-free EPUBs, plain-text files and pasted text into chaptered M4B audiobooks with cover art, narrated locally on your Mac with 28 English voices. No account, no subscription, no upload and nothing extra to install.

![BookVoiced preparing an audiobook](https://raw.githubusercontent.com/claessee/BookVoiced/main/docs/screenshots/review-and-narrate.png)

## What's new in 1.1.0

- **Faster text-to-M4B conversion (~50% faster throughput on Apple Silicon)** — Compiled repeated MLX Kokoro inference calculations, removed unnecessary matrix operations, and reduced peak MLX memory usage (from 3.24 GB to 2.02 GB in controlled benchmarks).
- **Streaming AAC encoding** — AAC encoding now runs alongside speech synthesis as verified chunks complete instead of waiting until the entire book finishes narrating, eliminating the temporary full-book WAV file while keeping individual recovery chunks.
- **Faster startup and large-book loading** — Shared the voice-catalog request across workers, deferred loading speech dependencies until needed, and fixed quadratic scanning when reading large converter responses.
- **Faster watched-folder processing** — Batched queue-history writes and indexed duplicate detection while preserving existing history files and recovery behavior.
- **Accurate resume reporting** — Fixed the completion event's reused-chunk count so fresh, partial, and fully resumed conversions report the exact number of verified reused chunks.
- **Unchanged audio and compatibility** — The full-precision Kokoro v1.0 model, voices, pronunciation, chunk boundaries, playback speed, chapter timing, and AAC bitrate are unchanged.

## Install

1. Download **BookVoiced-1.1.0-arm64.dmg** below.
2. Open it and drag **BookVoiced** to **Applications**.
3. Open BookVoiced from Applications.

Requires a Mac with Apple Silicon and macOS 15.6 or later. English narration only. The app is signed with Developer ID and notarized by Apple. BookVoiced reads DRM-free content only; use it with books and text you have the right to convert.

## Licence and source code

BookVoiced is free software under the **GNU Affero General Public License v3.0 or later**. Bundled third-party components keep their own licences (AGPL-3.0 EbookLib; GPL-3.0 phonemizer and eSpeak NG; LGPL-2.1 FFmpeg, libsndfile and GNU libiconv; MIT Apple MLX, mlx-audio and kokoro-onnx code; ISC librosa trim; Apache-2.0 Kokoro-82M weights and voices). Full notices are in the app under **Licences and Sources…**.

The complete corresponding source for this exact release is attached below and is free to download:

- [BookVoiced-source.tar.gz](https://github.com/claessee/BookVoiced/releases/download/v1.1.0/BookVoiced-source.tar.gz): the app, the narration engine (`Engine/`), build scripts, tests and documentation.
- [BookVoiced-dependency-sources.tar.gz](https://github.com/claessee/BookVoiced/releases/download/v1.1.0/BookVoiced-dependency-sources.tar.gz): third-party dependency sources, build scripts and notices.
- [SOURCE-MANIFEST.json](https://github.com/claessee/BookVoiced/releases/download/v1.1.0/SOURCE-MANIFEST.json) and [SHA256SUMS](https://github.com/claessee/BookVoiced/releases/download/v1.1.0/SHA256SUMS) to verify the downloads.

GitHub's automatic "Source code" archives do not contain the collected dependency sources or the model weights; use the archives above.

This release is built from commit `3966b3a`.

## Checksums (SHA-256)

```
4f9b192a1b303308e7871222ea27ac84842f4274eb2c0c155ea51cee47aed189  BookVoiced-1.1.0-arm64.dmg
2718e21301eba856d753b862857b7f2761f48da24f07fe5e99c83ddbe8a61f15  BookVoiced-source.tar.gz
f5c891a5b7170945961925fd66021bcdad9ab0f427f1c0e74cff63e78d1ef3a8  BookVoiced-dependency-sources.tar.gz
9f0720a1e518b073ab4f12cdfc1e7b39929ff1c9e9bd51b4794836f6984b81ef  SOURCE-MANIFEST.json
1ffb4b3a5950efb392aa8e8be4958a5324f10dc3b42dada053005ad8aabc1d25  INSTALL.md
```
