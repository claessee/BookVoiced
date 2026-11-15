# BookVoiced v1 verification

Date: 2026-09-30

**Historical prototype evidence.** This report describes the unsandboxed macOS 14 build. See [current release status](../HANDOFF.md#current-status) for the portable, sandboxed macOS 15.6+ app.

## Findings and migration

The original Python converter already implemented EbookLib spine extraction, TOC-aware section naming, phoneme-limited Kokoro synthesis, model verification, hash-validated resumable WAV chunks, FFmpeg AAC/chapter/cover packaging, full-file decode, and publication only after verification. Those algorithms remain the sole implementation.

The former standalone Swift client used absolute developer paths, omitted the cover, displayed the complete text regardless of chapter selection, and had minimal process/lifecycle handling. It is preserved as an uncompiled text archive in the converter's `legacy/` directory. Its build script now builds the native Xcode project. The terminal launcher remains available and derives its own directory.

Backend changes are limited to an opt-in data-root environment variable, cover bytes in structured inspection, a lightweight voice/language capability event, structured inspection errors, a verification-phase event, and correct FFmpeg concat quoting for apostrophes in folder names. Pipeline identity, chunk planning, narration, recovery checks, packaging, and output verification are retained.

## Project and interface

The shared BookVoiced scheme contains a native macOS SwiftUI application and XCTest target. App, Models, Services, Views, and Resources have distinct responsibilities. Build-time copying packages canonical Python files without maintaining another backend. The local environment is selected through native onboarding and remembered as a user preference. Swift contains no EPUB parser, TTS engine, or M4B generation implementation.

The light native interface uses neutral surfaces, thin borders, muted teal accents, generous spacing, a serif book title and reading area, and system typography for controls. A cover/metadata header sits above the section browser, selectable native text reader, and narration panel. Section and complete-text modes retain all extracted text and notices. Voice/pace/sample controls, explicit destination selection, conversion, phase progress, cancellation, errors, and Finder reveal are implemented. The status footer stays visible; narration controls can scroll at smaller sizes. Selectable metadata/path views use file identity to refresh when a book or output changes.

The generated icon combines an ivory open book with sound bars on a muted teal tile. Original artwork, a native rounded-tile formatting script, ten macOS AppIcon variants, and a later-art-pass brief are present.

## Verified evidence

- Debug and Release builds pass with Xcode 27. The project opens in the Xcode editor with BookVoiced / My Mac selected, and the editor's BuildProject operation reports success with no errors.
- Source compiler errors and warnings caused by the migration were fixed. Xcode emits its non-fatal “Metadata extraction skipped, no AppIntents.framework dependency found” tooling note. Test-host logs also contain system linkd service messages, which do not prevent build or tests.
- The full XCTest suite passes in `tests-streaming.log` and `BookVoiced-tests-streaming.xcresult`. Subsequent focused runs after lifecycle/directory/UI changes pass in `tests-final.log`.
- Native protocol tests exercise split Unicode JSONL, the last line without a newline, large stderr, cancellation before launch, and cancellation of a live process group with child-process reaping.
- The malformed-book test confirms a structured “not a valid EPUB ZIP archive” error, cleared inspection state, and recovery to idle.
- The supplied Daddy-Long-Legs EPUB was inspected through the app model and the live native file chooser: title Daddy-Long-Legs; author Jean Webster; English; cover; 20 sections; 241,069 characters; warnings/exclusions retained.
- Actual TTS previews passed. AVAudioPlayer started playback in the integration test, and the live UI generated a sample from section 2 and returned to Play Sample when playback ended. Section selection changed the text reader.
- The app model converted the complete supplied EPUB to `Daddy-long-legs-BookVoiced-smoke.m4b`. Existing 656 hash-verified chunks were reused, then the complete audio was assembled, encoded, checked, fully decoded, and published. This is a new packaging/verification run, not a claim that all narration was resynthesized.
- FFprobe evidence is in `smoke-ffprobe.json`: 14,124.697125 seconds (3h 55m 25s), 20 named chapters, AAC audio, title/artist metadata, embedded JPEG cover, and 175,584,372 bytes.
- A separate fresh two-section backend test generated new speech, interrupted after the first chunk, left no final output, resumed that chunk, generated the second, and verified chapters plus full decode. Evidence: converter `build/bookvoiced-resume-test.log`.
- A live native save-panel / Create Audiobook / Show in Finder run produced `BookVoiced-live-ui.m4b` from the two-section fixture. Finder visibly selected that exact file in the chosen Verification folder.
- After the selectable-label refresh, a live destination change visibly displayed `BookVoiced-Daddy-long-legs.m4b` and the chosen Verification folder. The app is left open with the supplied book loaded. The former launchable prototype bundle is archived, and its original build/BookVoiced.app location now contains the native app.
- All bundled Python source files match the canonical backend byte-for-byte. Info.plist/project syntax, shell syntax, icon resources, and strict ad-hoc code-sign verification pass. Active app source and project scripts contain no user-specific development paths.

## Remaining limits

This is a usable local v1 with a connected prepared Python environment, model files, and FFmpeg/ffprobe. It is not yet a self-contained installer for other Macs. Minimum macOS is 14. Builds are ad-hoc signed and unsandboxed; Developer ID signing, notarization, App Store distribution, and a bundled portable engine are not part of this delivery. English is the supported narration language; non-English metadata is explained and requires confirmation. DRM and image-only books remain unsupported. Playback was exercised programmatically and in the interface; a human listening/voice-quality review was not performed.
