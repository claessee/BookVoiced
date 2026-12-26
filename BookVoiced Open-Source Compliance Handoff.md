# BookVoiced v1.0.0 — Publication & Open-Source Compliance Handoff

## 1. Release overview
- **App:** BookVoiced 1.0.0 (build 1) — free, offline macOS app for narrating DRM-free EPUBs, `.txt` files, and pasted text into chaptered M4B audiobooks with 28 bundled English voices.
- **Requirements:** Apple Silicon Mac, macOS 15.6 or later. No Python/Homebrew or account required.
- **Licence:** Original app, narration engine (`Engine/`), and integration code are licensed under **AGPL-3.0-or-later**. Bundles AGPL-3.0 (EbookLib), GPL-3.0 (phonemizer, eSpeak NG), LGPL-2.1 (FFmpeg 8.0.1, libsndfile 1.2.2, GNU libiconv 1.18 in lxml), MIT (Apple MLX, mlx-audio, kokoro-onnx), ISC (librosa trim), and Apache-2.0 (Kokoro-82M v1.0 MLX weights + voices).
- **Verified candidate directory (already Developer ID signed, Apple notarized, stapled, Gatekeeper-accepted, and M1 Mac mini tested):**
  `dist/BookVoiced-20261130-102842-prepare.QcRBjs/`
  (local `v1.0.0` build copies removed 26 December 2026; the published files are hosted on GitHub Release `v1.0.0`.)
- **Matched Git commit:** `5144602e62b55e83c11b0b60c49f29c4ab94f8aa` (commit `HANDOFF.md` update if desired before tagging, or tag `5144602e62b55e83c11b0b60c49f29c4ab94f8aa`).

## 2. Exact files to publish TOGETHER on GitHub Release `v1.0.0`
Upload ALL 6 files below on the same GitHub Release (`https://github.com/claessee/BookVoiced/releases/tag/v1.0.0`).
(Renaming the stapled DMG to `BookVoiced-1.0.0-arm64.dmg` is safe and does not invalidate its signature or staple; just ensure `SHA256SUMS` matches the uploaded filenames.)

1. **`BookVoiced-1.0.0-arm64.dmg`** (copy/rename of `BookVoiced-arm64-notarized-notarize.UDmpcK.dmg`, 412 MB)
   - SHA-256: `801e427cf7de6346b55735c5621bbf5b10913e9030f1f3d7e7469e01a7ba46da`
2. **`BookVoiced-source.tar.gz`** (1.4 MB — original app, `Engine/`, scripts, tests, docs, `LICENSE`, vendored `LICENSE` files)
   - SHA-256: `fe222157ddbc36add6122a97533f821486d353fa20a5958897e6f8946832f95e`
3. **`BookVoiced-dependency-sources.tar.gz`** (173 MB — all third-party dependency source archives, build scripts, and notices)
   - SHA-256: `c500e70792fd2f9e2a2c50b77ead2810a5fb0acaf497af3eafad89724648b06a`
4. **`SOURCE-MANIFEST.json`** (per-file SHA-256 manifest of the source snapshots)
   - SHA-256: `13a1d6d87c817a6d27992a27b6a33ad1f74f524a907701addca4c5d9a298ba4e`
5. **`INSTALL.md`**
   - SHA-256: `1ffb4b3a5950efb392aa8e8be4958a5324f10dc3b42dada053005ad8aabc1d25`
6. **`SHA256SUMS`** — generate a clean `SHA256SUMS` containing ONLY the 5 published filenames above (do NOT include `BookVoiced-arm64-private-test.dmg`, `BookVoiced-arm64-signed-sign.VTFGTa.dmg`, or `PREPARATION.json`, and do NOT upload those intermediate files).

## 3. GitHub Release steps (with Claes's approval)
1. Switch `claessee/BookVoiced` visibility from **Private** to **Public** (required for unauthenticated downloads and for BookVoiced's in-app update checker at `https://api.github.com/repos/claessee/BookVoiced/releases/latest`).
2. Create a **non-prerelease** GitHub Release with numeric tag **`v1.0.0`** (must be numeric and non-prerelease so the in-app updater can compare versions).
3. Upload the 6 assets listed in Section 2 to that `v1.0.0` release.
4. In the GitHub Release notes, clearly state:
   - Free, offline local English audiobook narration for DRM-free EPUBs, `.txt` files, and pasted text (Apple Silicon, macOS 15.6+).
   - Original code is licensed under **AGPL-3.0-or-later**; upstream dependency and Kokoro model licences remain intact (see **Licences and Sources…** in the app menu).
   - Direct links to the version-matched free source archives (`BookVoiced-source.tar.gz` and `BookVoiced-dependency-sources.tar.gz`) attached to this same `v1.0.0` release (note that GitHub's automatic source ZIP omits collected dependency sources and model weights).

## 4. Website download page requirements (AGPL-3.0 / GPL-3.0 / LGPL-2.1 compliance)
Because BookVoiced bundles AGPL-3.0, GPL-3.0, and LGPL-2.1 open-source software, offering the DMG for free on the website MUST provide equivalent, version-matched access to the Corresponding Source:

1. **Best & simplest approach:** Link the website's **Download BookVoiced (macOS, Apple Silicon)** button to the GitHub Release `v1.0.0` DMG (`https://github.com/claessee/BookVoiced/releases/download/v1.0.0/BookVoiced-1.0.0-arm64.dmg`) OR the release page (`https://github.com/claessee/BookVoiced/releases/tag/v1.0.0`).
2. **Mandatory links right next to the download button (whether the DMG is linked from GitHub or self-hosted on the website):**
   - **Source code (v1.0.0):** direct link to `BookVoiced-source.tar.gz` on the `v1.0.0` release (`https://github.com/claessee/BookVoiced/releases/download/v1.0.0/BookVoiced-source.tar.gz`)
   - **Third-party dependency sources & rebuild instructions (v1.0.0):** direct link to `BookVoiced-dependency-sources.tar.gz` on the `v1.0.0` release (`https://github.com/claessee/BookVoiced/releases/download/v1.0.0/BookVoiced-dependency-sources.tar.gz`)
   - **Checksums:** direct link to `SHA256SUMS` on the `v1.0.0` release
   - **GitHub repository:** `https://github.com/claessee/BookVoiced`
   - **Licence notice:** state that BookVoiced is free and open-source under **AGPL-3.0-or-later**, includes third-party open-source components (EbookLib, phonemizer, eSpeak NG, FFmpeg, libsndfile, GNU libiconv, Apple MLX, Kokoro-82M Apache-2.0 weights, etc.) under their respective licences, and keep the version-matched source archives available for as long as the v1.0.0 binary is distributed.
3. **Do NOT** link only to a moving `main` branch or GitHub's auto-generated ZIP as the source offer — always keep the exact `v1.0.0` source tarballs linked alongside the `v1.0.0` DMG.
4. **Copy/positioning:** Describe BookVoiced strictly as a local offline tool for **DRM-free** EPUBs, text files, and pasted text on Apple Silicon Macs (macOS 15.6+, English voices).