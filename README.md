# BookVoiced

A native SwiftUI macOS menu-bar utility for turning DRM-free EPUBs, plain-text files, and pasted text into M4B audiobooks. English narration runs locally through the existing Kokoro / FFmpeg converter. An optional watched folder converts incoming `.txt` files automatically, including files saved to iCloud Drive from an iPhone.

Read [PRODUCT.md](PRODUCT.md) for the product definition and [AGENTS.md](AGENTS.md) for repository working instructions. The Python converter is an external project and is deliberately excluded from Git; this repository tracks the native app and its tooling. Build products, installers, models, generated dependency notices, personal media, and verification snapshots also stay local.

## Menu bar and text workflow

BookVoiced runs in the menu bar with no Dock icon. Its first launch opens the setup workspace; subsequent launches start quietly in the background. Use **Open BookVoiced…**, **Open EPUB or Text…**, **Paste Text…**, or **Automatic Narration…** from its book icon. Reopening the application also shows the workspace. Closing the workspace window keeps monitoring active. **Quit BookVoiced** stops the app; unfinished automatic work resumes when it next launches. **Launch at Login** uses macOS Login Items and can be enabled from the menu or Automatic Narration settings.

Manual input accepts `.epub` and `.txt` files through the chooser, drag and drop, and Open With. **Paste Text…** opens a text editor with a title and clipboard button. Review the text, audition a voice, choose an output, and create the audiobook. Text files support UTF-8 (with or without a BOM) and UTF-16 with a BOM. Empty, binary, and undecodable text produces a readable error. Every text file becomes one named chapter, using its filename as the title. EPUB chapter behavior is preserved. PDF support is deferred.

Text and EPUB sources without a cover receive a local 1200 × 1200 BookVoiced cover with the document title, using the app's teal and ivory artwork. The inspection preview shows the same image that is embedded in the M4B; existing EPUB covers are preserved. Both manual and automatic narration use this behavior without additional settings. The converter checks that the expected artwork is present before publishing. After saving, BookVoiced also applies the embedded artwork as a Finder custom icon when the destination supports it. The embedded cover travels with the M4B independently of Finder metadata.

To set up automatic conversion:

1. Open **Automatic Narration** and select a **Text inbox** and an **Audio folder**. These can be folders in iCloud Drive, such as `BookVoiced/Inbox` and `BookVoiced/Audio`.
2. Choose the automatic voice and pace, then enable **Monitor folder**. These settings are independent of manual narration. New jobs retain the voice and pace they were queued with.
3. Save a `.txt` file to the inbox from any device. BookVoiced waits for its iCloud download and a stable file size/modification date, reads a coordinated immutable snapshot, and queues it.
4. Collect the verified `.m4b` in the audio folder. Only the finished file is published there; speech chunks and temporary audio stay in the app container.

Monitoring checks the selected folder directly every five seconds and catches up after sleep or relaunch. Nested folders, hidden files, symbolic links, PDFs, and audio files are ignored. Existing unprocessed `.txt` files are included when monitoring starts. Originals remain untouched. Repeated scans and relaunches do not duplicate a known filename/content version. Editing the source queues a new version; output-name collisions receive ` (2)`, ` (3)`, and so on. Automatic output never replaces an existing file.

Folder access is retained using app-scoped security bookmarks. Configuration, input-version identities, immutable queued text, and job history are saved in `AutomaticNarration/` inside the app data folder. Interrupted jobs return to the queue, successful publication is recognized during recovery, and verified audio is retained if external saving fails. **Retry** reuses that verified audio. Choosing a new audio folder repairs the output grant for failed jobs. Failed files remain visible in history and are retried explicitly. If history is corrupt or cannot be saved, monitoring stops so it does not silently discard deduplication records.

Manual and automatic synthesis share one narration lane; manual inspection remains available during an automatic conversion. Pausing monitoring allows the current job to finish. The Mac must be awake to begin work; an active automatic conversion prevents idle system sleep until it has finished saving. iCloud sync can add delay before input arrives and after audio is published. Playback on the phone uses the selected player's Files import or share workflow.

## Open and build

Open `BookVoiced.xcodeproj`, choose the shared **BookVoiced** scheme, and Run. Requires macOS 15.6 or later and Xcode 15 or later (verified with Xcode 27).

The build copies Python source directly from the existing converter repository; it does not maintain another backend implementation. `BOOKVOICED_BACKEND_ROOT` defaults to `$(SRCROOT)/../../epub-to-m4b`. If either repository moves, change that build setting to the converter folder.

```sh
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData build
```

The resulting app is `build/DerivedData/Build/Products/Release/BookVoiced.app`. `scripts/build-and-open.sh` builds it and connects the adjacent converter automatically. It accepts a `BOOKVOICED_BACKEND_ROOT` environment override.

## Portable offline app

The portable build includes a frozen Python 3.12.14 engine, Kokoro FP32 model and all 28 English voices, eSpeak NG, libsndfile, FFmpeg, and ffprobe. Python, Homebrew, an account, and model downloads are unnecessary on the destination Mac. This distribution is for **Apple Silicon and macOS 15.6 or later**. Intel support requires a separate compatible runtime build.

```sh
scripts/build-portable.sh
```

The output is a drag-to-Applications DMG in `dist/`. This creates a private test build with ad-hoc signing. For a public signed release, follow [Distribution/RELEASE.md](Distribution/RELEASE.md).

The included engine connects automatically. Models stay inside the app; imported EPUBs, previews, verification records, and resumable jobs are stored in the app’s sandbox container under `~/Library/Containers/studio.klarhet.bookvoiced/Data/Library/Application Support/BookVoiced`. Source and dependency notices are included under `Contents/Resources/Notices`. The frozen engine lives in a separate helper app so native libraries and data occupy the correct locations for code signing.

The packaging scripts use a pinned portable Python rather than Homebrew Python, build minimal FFmpeg without Homebrew libraries, rebuild eSpeak with a 4096-byte data path buffer, and build libsndfile with external codecs disabled. Every Mach-O file is audited for architecture, deployment target, external library paths, and rpaths before packaging. macOS 15.6 is the build target; running on a real 15.6 Mac remains an additional release check.

## Sandboxed engine

Both Debug and Release enable App Sandbox and include the frozen engine by default. Prepare it with `scripts/build-portable.sh` before building on a new checkout. External Python environments cannot be executed through a user-selected file grant; the app requires its included engine. `BOOKVOICED_BACKEND_ROOT` remains a build-time source/model location only.

The engine loads the signed eSpeak library directly from its bundle, sharing one instance per serial helper process instead of creating temporary executable copies. ONNX telemetry is disabled before runtime initialization.

The app has App Sandbox, user-selected read/write access, and app-scoped security bookmarks for the selected watch folders. The engine, FFmpeg, and ffprobe each have exactly the App Sandbox and sandbox-inheritance entitlements. Libraries receive code signatures without executable entitlements. Xcode signs nested code with its selected signing identity before signing the main app; `scripts/sign-app.sh` preserves the same sandbox configuration during distribution signing. `scripts/audit-sandbox.py App.app` rejects missing helpers, unexpected sandbox permissions, and invalid nested signatures. Use `--development` for Xcode development signatures, which also contain `get-task-allow`; distribution auditing rejects that debugging entitlement.

EPUB selection, drops, and Open With grants are held while copying the input into the container. Inspection, previews, conversion, and verification use that copy. The user must select the output through Save; choosing an EPUB does not authorize writing beside it. Only the verified M4B is published through coordinated atomic saving, while the destination grant remains active. Failed publication retains the verified artifact in the container. No network, broad folder, external-execution, or sandbox exception entitlements are used.

## Workflow

1. Choose an EPUB or `.txt` file, drop it into the window, open it with BookVoiced, or use **Paste Text…**.
2. Review title, author, language, cover, spine sections, complete extracted text, notices, and exclusions. Selecting a section changes the text reader; **All** shows the entire extraction. Text remains selectable and read-only.
3. Choose one of the backend's 28 English voices and a pace from 0.5× to 2×. **Listen to a Sample** uses actual text from the selected section. Changing voice, pace, or section invalidates the sample.
4. Choose a destination, then **Create Audiobook**. An existing file requires an explicit replacement confirmation and is replaced only after verification.
5. Follow phase-specific progress, cancel safely, or **Show in Finder** when the verified M4B is ready.

All included sections are narrated. Selecting a section only chooses which text/sample to inspect; it does not silently remove other sections from conversion. Non-English language metadata produces a clear English-voice notice and confirmation. DRM and malformed/image-only EPUBs return the backend's explanation.

## Structure

- `BookVoiced/App/`: application lifecycle, menus, single window, safe quit.
- `BookVoiced/Models/`: typed JSON protocol and main-actor window state.
- `BookVoiced/Services/`: engine configuration and asynchronous subprocess transport.
- `BookVoiced/Views/`: book header, section inspector, native text reader, narration controls, status, and onboarding.
- `BookVoiced/Resources/`: Info.plist and asset catalog, including ten AppIcon variants.
- `BookVoicedTests/`: protocol/pipe/cancellation tests and real local-engine integration tests.
- `scripts/`: canonical-source build copy, build-and-open helper, icon asset formatting.
- `Design/`: original generated icon artwork and design brief.
- `Verification/`: build/test evidence and smoke-test output (large generated audio is ignored).
- Existing `epub-to-m4b/src/epub_to_m4b/`: the sole extraction, TTS, recovery, packaging, and verification implementation.

## Process and recovery behavior

Pipe reading, JSON decoding, Python, and FFmpeg run off the main thread. Ordered JSONL events arrive before the completion callback. Cancellation signals the entire process group, allows a graceful stop, then escalates after 8/12 seconds if necessary. Quit during a task confirms cancellation and waits for cleanup. Saved verified chunks remain available for a matching book/model/voice/speed/pipeline job. Preview audio owned by this app is removed when invalidated.

The completion UI requires a `complete` event, successful process exit, and an existing final output. The backend verifies AAC, named chapter boundaries, duration, metadata, and a full decode before publishing the file. It preserves the original input and does not implicitly overwrite outputs.

## Tests

```sh
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData test
```

The sandbox integration suite uses a generated two-chapter EPUB with a PNG cover included only in Debug builds. It checks the bundled engine, 28 voices, inspection, actual TTS preview and AVAudioPlayer playback, verified conversion, refused overwrite preservation, and confirmed replacement. Xcode injects a broad read exception into XCTest hosts, so the negative test explicitly skips in that environment. `scripts/verify-sandbox.sh` compiles the same app model and transport into a separately signed harness with the exact production sandbox entitlements. That harness checks app/ffprobe denial of an unselected EPUB, actual preview playback, conversion, refused overwrite preservation, replacement, and cancellation after narration starts. The malformed-book check exercises structured errors. The subprocess suite checks split Unicode JSONL, final-line delivery, large stderr, and cancellation/child cleanup. `TextAndFolderTests` adds real pasted-text and watched-text narration, immutable snapshots, stable-file detection, persistent deduplication, interrupted-state recovery, collision preservation, and retrying a failed save without synthesizing again. Run the adapter checks with `build/portable/python/bin/python3 scripts/test-text-input.py`.

Native Open and Save panel checks and build/signature evidence are recorded in [Verification/Sandbox/REPORT.md](Verification/Sandbox/REPORT.md). TestFlight still requires Apple distribution signing, an App Store provisioning profile, and App Store Connect validation/upload; the Developer ID workflow in [Distribution/RELEASE.md](Distribution/RELEASE.md) is for distribution outside the store.
