# BookVoiced

**Turn books and text into audiobooks, locally on your Mac.**

BookVoiced is a native macOS menu-bar app that turns DRM-free EPUBs, plain-text files, and pasted text into M4B audiobooks with local English narration, named chapters, and cover artwork. It is designed for the simple moment when someone has something they want to read, but would rather listen.

## The product experience

BookVoiced stays in the menu bar and opens a workspace when needed. The user can convert something deliberately, or leave a watched folder running in the background. Closing the workspace keeps automatic narration active.

### Convert a file or pasted text

1. Open or drop an EPUB or `.txt` file, or paste text and give it a title.
2. Review the extracted text, chapter order, title, language, and cover.
3. Choose a local voice and pace, and listen to a sample of the actual text.
4. Choose where to save the audiobook and start conversion.
5. Collect the verified M4B and open or import it in an audiobook player.

EPUBs retain their extracted reading order and named chapter boundaries. Plain-text input becomes one chapter named from its filename or supplied title. Selecting a section controls inspection and the sample. Uncheck sections to omit them from narration; at least one must remain included. The source is unchanged, and cover artwork is independent of the spoken cover section. Choices apply to the open book and are reset when another file is opened.

### Let a folder do the work

The user selects a text inbox and an audio output folder, chooses a voice and pace, and enables monitoring. BookVoiced waits for new text files to finish downloading and become stable, then converts them one at a time.

The folders can be in iCloud Drive. This supports a workflow in which text saved from another device arrives on the Mac and a finished M4B appears in the shared audio folder. The Mac must be awake and the app running; iCloud can add transfer delay. Importing and playing the audiobook on a phone remains the responsibility of the chosen player.

Original text files remain untouched. Known input versions are not repeatedly converted, edited text produces a new version, and output collisions receive numbered filenames. Failed jobs remain visible and can be retried. If audio was already verified but saving failed, retrying reuses that audio.

## Narration and output

- English speech runs locally using the included Kokoro engine and voice models.
- The prepared runtime includes 28 English voices, with George as the current default.
- Pace can be adjusted from 0.5× to 2×.
- Output is an AAC M4B with title metadata and named chapter markers.
- Existing EPUB covers are preserved. Sources without a cover receive a local BookVoiced cover with the document title. The default selects a coordinated teal, slate, or moss palette consistently from the title; either workflow can instead choose a specific palette.
- Artwork is embedded in the M4B so it travels with the file. BookVoiced also sets a Finder custom icon when the destination supports it.
- Completed audio, chapter boundaries, metadata, and expected cover presence are checked before publication. Audio also undergoes a full decode check.

The inspection preview shows the artwork that will be embedded. Creating a cover requires no image-generation service or account, and choosing a different palette is optional.

## Privacy and reliability

Narration is performed on the Mac. The packaged app does not require a narration account, API key, cloud speech service, Python installation, or Homebrew installation on the destination machine. Build preparation downloads its runtime and model dependencies; the prepared narration runtime can work offline. If the user selects iCloud folders, Apple's normal file synchronization still applies.

The app uses macOS App Sandbox and native file/folder selection. It copies selected inputs into its container, performs conversion there, and publishes only verified output through the selected destination grant. It has outgoing network access for GitHub update checks; narration remains local.

Long conversions report progress and can be cancelled. Verified speech chunks support resuming a matching conversion. Manual and background narration share one serial lane, while inspection remains available during background work. An active conversion prevents idle system sleep; queued work catches up after sleep or relaunch.

## Design principles

- **A useful result with few decisions.** Open text, choose a voice, save an audiobook.
- **Native macOS behavior.** A menu-bar presence, standard Open and Save panels, security-scoped folder access, and an optional Launch at Login setting.
- **Readable before listenable.** Users can inspect the exact extracted text before creating speech.
- **Local and predictable.** No per-conversion service dependency or surprise output replacement.
- **Quiet presentation.** Restrained teal and ivory, generous spacing, and a focus on the text and narration rather than a general-purpose audio studio.

## Scope and limits

The current portable target is **Apple Silicon, macOS 15.6 or later**. The included voices narrate English. Non-English source metadata produces a warning; the product is not a translation service.

BookVoiced accepts DRM-free text EPUBs, supported plain-text encodings, and pasted text. PDF extraction, OCR, DRM removal, raw-audio transcription, audio editing, and cloud-based narration are outside the current scope. Automatic monitoring processes `.txt` files directly in the chosen inbox; it does not recursively import every document type.

M4B compatibility, file import, and playback behavior depend on the chosen player. Local conversion and metadata verification do not establish acceptance on every Mac, phone, or audiobook app.

## Repository and build boundary

This repository is self-contained: it holds the native SwiftUI app, its tests, the Python narration engine in `Engine/`, production icon assets, and build/distribution tooling. Nothing outside this folder is needed to build.

The engine (`Engine/src/epub_to_m4b`) is responsible for extraction, speech synthesis, recovery, M4B packaging, and audio verification. BookVoiced's Swift code supplies the native interface, queue, file-access lifecycle, and local fallback-cover composition. `BOOKVOICED_BACKEND_ROOT` defaults to `$(SRCROOT)/Engine`.

The Kokoro model files (`Engine/models/kokoro-v1_0-mlx.safetensors`, `kokoro-v1_0-mlx-config.json`, `voices-v1.0.bin`) are too large for Git and stay local and git-ignored; `Engine/models/verified-models.json` records their download URLs, sizes and SHA-256. A fresh clone needs those three files placed in `Engine/models/` and the portable runtime prepared. A packaged standalone app includes its frozen narration helper and required runtime resources. See [README.md](README.md) for engineering instructions and [Distribution/RELEASE.md](Distribution/RELEASE.md) for distribution requirements.

## Delivery status

The native app, local conversions, watched-folder workflow, embedded artwork, and Finder icons have been exercised locally. Verification reports are dated evidence, not an assertion of a public release. Free GitHub distribution, Developer ID signing, notarization, another-Mac acceptance, and physical phone playback are separate steps and must be described as verified only when they have actually been completed.
