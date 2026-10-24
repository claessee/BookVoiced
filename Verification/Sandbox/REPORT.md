# BookVoiced sandbox verification — 2026-09-30

Sandbox implementation, automated conversion verification, and native external-file opening and saving checks are complete.

## Implementation

- Debug and Release enable App Sandbox and bundle the frozen engine by default. Automatic Apple Development signing is configured for team `7GX5QZJHW2`.
- The app requests only App Sandbox and user-selected read/write access. Xcode development signatures also include `get-task-allow`; distribution auditing rejects that debugging grant.
- BookVoicedEngine, FFmpeg, and ffprobe have exactly App Sandbox and sandbox inheritance. All nested native libraries are signed with the same identity before the app is signed. No network permissions or sandbox exceptions are used.
- EPUB panel/drop/Open With access is retained while importing an immutable copy into the container. Inspection, preview, conversion, and verification use that copy.
- Output selection is explicit. Conversion finishes inside the container; coordinated atomic publication saves only the verified artifact to the selected URL. Refused replacement preserves the existing file. Failed publication retains the verified staging file.
- The frozen phonemizer adapter uses one in-bundle eSpeak library instance per serial helper process, avoiding temporary executable copies that stalled sandboxed loading. ONNX telemetry is disabled before initialization. The canonical conversion backend remains unchanged.

## Verified

Release build: **passed**, Apple Development signed with hardened runtime, deployment target macOS 15.6, tested on Apple Silicon / macOS 27.0.1. See `build-release.log` and `signing-release.txt`. The only compiler warning is skipped App Intents metadata extraction because this app has no AppIntents dependency.

Both the Release development-signature audit and the strict harness-signature audit passed with no problems: `audit-release.json`, `audit-harness.json`.

The harness compiles the actual app model, subprocess transport, protocol, and file-access services into a separate signed app with the same bundled resources/helpers. It has the exact app sandbox entitlements, without XCTest exceptions or a debugging grant. A signing-team-specific bundle identifier avoids container ownership conflicts between development certificates.

Final harness results (`harness.log`):

1. An existing unselected EPUB outside the container is denied to the app.
2. The same EPUB is denied to inherited ffprobe with `Operation not permitted`.
3. The included engine exposes all 28 voices.
4. The generated covered EPUB is inspected correctly: two chapters and a cover.
5. No sibling output is implicitly authorized by opening an EPUB.
6. Actual Kokoro synthesis and AVAudioPlayer preview playback succeed.
7. Conversion, FFmpeg packaging, backend AAC/chapter/metadata/full-decode verification, and publication in the container succeed.
8. Unapproved replacement is refused; the original bytes remain unchanged.
9. Confirmed replacement succeeds.
10. Narration reaches progress, then cancellation completes successfully.

The corrected XCTest run passed: **7 passed, 1 skipped, 0 failures**, in 10.763 seconds. See `tests-final.log` and `Tests-final.xcresult`. The test bundle uses the same Apple Development team as its hardened host; ad-hoc test signing caused a library-validation failure and was corrected. The negative-access test explicitly skips when Xcode injects read access to `/`; the independently signed harness provides that evidence without the exception. The earlier copied-eSpeak-library stall was resolved by the bundled-library adapter.

## Native external-file checks

Performed after unlocking the Mac using the Release app at `build/SandboxDerivedData/Build/Products/Release/BookVoiced.app`:

- Native Open selected `build/portable/covered-fixture.epub` outside the container. Inspection showed the title, author, cover, two sections, and 282 characters. Actual sample synthesis completed and exposed sample playback.
- Native Save selected `Verification/Sandbox/Native-panel-output.m4b`, outside the container. Conversion and publication completed with the app reporting verified chapters and audio.
- Cancelling the app's replacement confirmation preserved the existing file byte-for-byte, checked against `native-output-before.sha256`.
- Selecting that existing destination through Save, accepting the native replacement prompt, and confirming replacement in the app completed successfully. Show in Finder revealed the correct saved artifact.
- Finder Open With selected this exact Release app for the fresh external `Open-with-fixture.epub`. Inspection succeeded and output selection reset correctly. The default EPUB association was not changed.

Independent ffprobe inspection (`native-output-ffprobe.json`) found AAC audio, the PNG cover, two named chapters, a 19.755-second duration, and the expected title and author. Full audio decoding succeeded both before and after replacement (`native-output-decode.log`, `native-replacement-decode.log`, exit status 0).

Drag-and-drop was not separately exercised through the native UI; it shares the security-scoped import service used by the verified Open and Open With flows.

## Reproduction and TestFlight scope

Run `scripts/verify-sandbox.sh` from an unlocked local Terminal with the project's Apple Development identity available. Prerequisite: the prepared portable Python, native dependencies, model files, and canonical converter. The script builds the engine and Release app, audits signing/entitlements, compiles/signs the independent harness, and runs its checks. Native panel tests are separate.

App Store distribution signing, provisioning, export validation, and TestFlight upload remain outside this verification. No App Store Connect submission was performed. Existing private-test DMGs and previously built app copies have not been replaced.

Reference: [Apple sandbox inheritance](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html), [Apple sandbox file access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox).
