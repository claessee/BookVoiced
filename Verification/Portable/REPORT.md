# Portable BookVoiced verification — 2026-09-30

The private test installer is `dist/BookVoiced-2026-09-30-arm64-private-test.dmg` (approximately 407 MiB). It includes the app, an Applications shortcut, and installation instructions. It has local ad-hoc app signatures; distribution signing and notarization are assigned to Claes and have not been performed.

## Verified

- Release build succeeds with the app and project deployment targets set to macOS 15.6, for Apple Silicon.
- Python 3.12.14, Kokoro model and all 28 English voices, rebuilt eSpeak NG 1.52, rebuilt libsndfile 1.2.2, minimal FFmpeg 8.0.1, and ffprobe are bundled.
- Audit of 32 native binaries found no deployment target later than 15.6, no external non-system library dependency, and no external rpath. The original Homebrew Python required macOS 26 and is excluded from the portable build.
- The six protocol/cancellation/malformed-book tests passed in `BookVoiced-portable-fixed-tests.xcresult`. The real bundled-engine integration test passed in `BookVoiced-portable-final-tests.xcresult`; its earlier failure was only a comparison of `/var` versus `/private/var` aliases and the final assertion normalizes those paths.
- Real George M4B conversion and Fable WAV preview succeeded. Santa conversion produced a fully decoded AAC M4B with two named chapters, correct title, and an attached PNG cover, confirmed independently by ffprobe.
- The app was copied into a long path containing spaces under `/private/tmp`. Onyx conversion succeeded with a cleared environment and `/usr/bin:/bin` PATH. The relocated app's strict recursive signature verification still passed after conversion, proving the app resources stayed unchanged.
- The updated native window automatically connected to the bundled engine and opened the supplied Daddy-Long-Legs EPUB, showing George and its British English narration description.
- DMG integrity verification and SHA-256 sidecar were generated. All shell scripts pass syntax checks.

## Remaining checks and decisions

- Actual runtime behavior on macOS 15.6 has not been exercised: the current host runs macOS 27. Binary deployment audits do not substitute for that test.
- Developer ID signing, notarization, stapling, and Gatekeeper distribution approval remain Claes's work. `Distribution/RELEASE.md` and `scripts/release.sh` contain the workflow.
- The requested Bill Oxley style is represented by local candidate voices, not an ElevenLabs voice or clone. George, Fable, Santa, and Onyx are available to audition; subjective similarity and raspiness require listening.
- Source licensing approval for a public converter distribution remains pending. Dependency source and license notices are included; no open-source license has been assigned to Claes's converter code or Swift UI without his approval. The release script checks this decision before public packaging.
- This installer supports Apple Silicon. It does not include an Intel engine.
