# BookVoiced working instructions

## Working preferences

- Answer questions without taking unrequested actions. For explicitly requested tasks, make reasonable assumptions for routine, reversible choices and finish the work. Ask only when missing information materially affects the result or authorization.
- Do not use sub-agents unless the user explicitly requests them.
- Batch independent read-only checks when practical. Keep dependent actions, edits, and approval-sensitive work serial.
- Search the current repository and directly relevant paths. Do not broadly search the user's home directory, unrelated projects, or session history.
- Preserve existing changes. Do not reset, clean, force-push, rewrite history, or remove local outputs without explicit authorization. Do not repeat completed checks without a concrete reason.

## Product and scope

Read [PRODUCT.md](PRODUCT.md) for the product definition and [README.md](README.md) for build and operational instructions. BookVoiced is a native macOS menu-bar app for local English narration of DRM-free EPUBs, text files, and pasted text into chaptered M4B audiobooks. Keep the interface calm and focused. Preserve both the manual and watched-folder workflows.

The current portable target is Apple Silicon and macOS 15.6 or later. Treat public distribution, notarization, App Store submission, another-Mac acceptance, and phone playback as separate verification steps.

## Architecture and external converter boundary

- `BookVoiced/App/` owns app lifecycle, menus, and the workspace window.
- `BookVoiced/Models/` owns UI state and the typed JSONL protocol.
- `BookVoiced/Services/` owns subprocess transport, file grants, the automatic queue, and local cover composition.
- `BookVoiced/Views/` owns the SwiftUI interface.
- `BookVoicedTests/` contains native unit and integration tests.
- `scripts/` contains build, packaging, signing, auditing, and fixture tools.

The Python converter is a separate project and must be excluded from this repository. `BOOKVOICED_BACKEND_ROOT` is an external build-time dependency; its current default is `../../epub-to-m4b` relative to the repository root. The build copies the converter into generated app resources and freezes it into a generated helper. These generated copies, Python runtimes, voice models, and build outputs remain ignored.

Do not vendor, move, duplicate, or commit converter source here. Do not reimplement extraction, synthesis, recovery, chapter packaging, or audio verification in Swift. If a request requires a converter change, identify that external scope and obtain authorization before changing that other project. Do not imply that pushing this repository also backs up the external converter.

## File access, conversion, and artwork

- Preserve App Sandbox and its existing narrow entitlements. Keep helper sandbox inheritance and signing intact. Do not introduce broad filesystem or network exceptions.
- Keep imported sources immutable. Hold native file/folder grants while reading or publishing. Run conversion inside the container, verify the M4B, and atomically publish the finished artifact through the selected destination grant.
- Never implicitly overwrite an output. Preserve collision numbering, persistent deduplication, cancellation, interrupted-job recovery, and retrying publication without re-synthesis.
- Keep manual and automatic narration in the existing shared serial lane. Closing the workspace must preserve monitoring; quitting must stop safely.
- Generate fallback covers locally with `AudiobookArtwork`. Preserve existing EPUB covers and use the same fallback image in the inspection preview and packaged M4B. Finder custom icons are an additional filesystem feature; the embedded cover is the portable artwork.
- Do not regenerate narration just to update artwork on an existing M4B. Verify unchanged audio and chapter timing before any requested replacement, and retain a local original until the update is verified.

## Verification

Use checks proportionate to the change and record material evidence limits. Do not add tests that merely restate a low-impact implementation. Reuse the existing integration tests for changes to conversion, publication, artwork, queueing, and recovery.

With the external converter and portable runtime already prepared:

```sh
build/portable/python/bin/python3 scripts/test-text-input.py
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData test
```

For runtime or sandbox changes, use `scripts/verify-sandbox.sh` when relevant. Xcode injects extra access into XCTest hosts; a passing XCTest run does not prove production sandbox denial. The separately signed harness tests actual app/helper restrictions. `Verification/Artwork/run-sandbox-check.sh` additionally exercises fallback covers and Finder icons against an already built Release app.

Do not repeatedly rebuild the complete portable runtime when a prepared engine and an ordinary app build suffice. Keep generated logs, test bundles, input snapshots, and media local. A successful build is not physical playback acceptance or a distribution release.

## Git, GitHub, and release boundaries

- Keep the GitHub repository private unless the user explicitly requests a visibility change.
- Track source, Xcode project configuration, production artwork, reviewed documentation, pinned requirements, and reproducible harness source.
- Honor `.gitignore`. Do not force-add Python converter source, builds, installers, personal text or audio, baselines, credentials, signing keys, or local configuration.
- Review the staged file list and content for sensitive information before committing or pushing. Inspect existing remote state before changing it. Never overwrite an unrelated repository.
- Keep credentials in the existing keychain/authentication tools. Do not print tokens or store them in files.
- Do not add an open-source license, publish installers, notarize, submit to Apple, or create a release unless requested. Dependency licensing and distribution approvals are documented in `Distribution/RELEASE.md`.
