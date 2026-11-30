# BookVoiced 1.0.0

**Turn books and text into audiobooks on your Mac. Free, open source and fully offline.**

BookVoiced turns DRM-free EPUBs, plain-text files and pasted text into chaptered M4B audiobooks with cover art, narrated locally on your Mac with 28 English voices. No account, no subscription, no upload and nothing extra to install.

![BookVoiced preparing an audiobook](https://raw.githubusercontent.com/claessee/BookVoiced/main/docs/screenshots/review-and-narrate.png)

## Highlights

- Review chapters and the full text, pick one of 28 English voices, set the pace from 0.5× to 2×, and hear a sample of your own book before converting.
- Chaptered M4B output with the book's own cover, or a generated cover when it has none. Every audiobook is fully decoded and verified before it is saved.
- Fast local narration on the Apple Silicon GPU through Apple MLX, with automatic CPU fallback.
- Automatic narration: watch an inbox folder (for example in iCloud Drive) and turn new text files into audiobooks in the background.
- Originals are never modified, overwrites need your confirmation, and interrupted jobs resume.
- Runs from the menu bar, with notifications and an optional update check.

## Install

1. Download **BookVoiced-1.0.0-arm64.dmg** below.
2. Open it and drag **BookVoiced** to **Applications**.
3. Open BookVoiced from Applications.

Requires a Mac with Apple Silicon and macOS 15.6 or later. English narration only. The app is signed with Developer ID and notarized by Apple. BookVoiced reads DRM-free content only; use it with books and text you have the right to convert.

## Licence and source code

BookVoiced is free software under the **GNU Affero General Public License v3.0 or later**. Bundled third-party components keep their own licences (AGPL-3.0 EbookLib; GPL-3.0 phonemizer and eSpeak NG; LGPL-2.1 FFmpeg, libsndfile and GNU libiconv; MIT Apple MLX, mlx-audio and kokoro-onnx code; ISC librosa trim; Apache-2.0 Kokoro-82M weights and voices). Full notices are in the app under **Licences and Sources…**.

The complete corresponding source for this exact release is attached below and is free to download:

- [BookVoiced-source.tar.gz](https://github.com/claessee/BookVoiced/releases/download/v1.0.0/BookVoiced-source.tar.gz): the app, the narration engine (`Engine/`), build scripts, tests and documentation.
- [BookVoiced-dependency-sources.tar.gz](https://github.com/claessee/BookVoiced/releases/download/v1.0.0/BookVoiced-dependency-sources.tar.gz): third-party dependency sources, build scripts and notices.
- [SOURCE-MANIFEST.json](https://github.com/claessee/BookVoiced/releases/download/v1.0.0/SOURCE-MANIFEST.json) and [SHA256SUMS](https://github.com/claessee/BookVoiced/releases/download/v1.0.0/SHA256SUMS) to verify the downloads.

GitHub's automatic "Source code" archives do not contain the collected dependency sources or the model weights; use the archives above.

This release is built from commit `2e61ae1` (tree `eea98946e09f59cb810d98407445fe8cfe463be4`). `SOURCE-MANIFEST.json` records `5144602`, the pre-publication ID of the same commit, which has identical contents.

## Checksums (SHA-256)

```
801e427cf7de6346b55735c5621bbf5b10913e9030f1f3d7e7469e01a7ba46da  BookVoiced-1.0.0-arm64.dmg
fe222157ddbc36add6122a97533f821486d353fa20a5958897e6f8946832f95e  BookVoiced-source.tar.gz
c500e70792fd2f9e2a2c50b77ead2810a5fb0acaf497af3eafad89724648b06a  BookVoiced-dependency-sources.tar.gz
13a1d6d87c817a6d27992a27b6a33ad1f74f524a907701addca4c5d9a298ba4e  SOURCE-MANIFEST.json
1ffb4b3a5950efb392aa8e8be4958a5324f10dc3b42dada053005ad8aabc1d25  INSTALL.md
```
