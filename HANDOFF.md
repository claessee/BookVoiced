# BookVoiced handoff

## Current status

Source at `5e9ed8e`: Apple Silicon, macOS 15.6+, version 1.0.0 (build 1).
After the [29 October Developer ID signed candidate](Distribution/RELEASE.md#dated-candidate-evidence--29-october-2026),
source gained coordinated quit for both workers
(`1998109`), queued folder grant renewal (`01b4c07`), helper process-group
cleanup (`cbef732`), and launch-to-workspace and GitHub update checks
(`da0eec8`). Regression tests exist in source. The 5 November Release build
attempt stopped before compilation for a missing Mac Development signing
identity/private key; no tests ran in that attempt. No matching newer signed
candidate or acceptance is established.

On 21 November 2026 the narration engine source moved into this repository
(`Engine/`; build default `$(SRCROOT)/Engine`). With the old external folder
moved aside, the frozen engine was rebuilt and matched `Engine/src`, the
Debug test suite passed (28 tests, 1 expected skip) and the engine resume check
passed. Model weights stay local and git-ignored in `Engine/models/`.

On 21 November 2026 narration moved to the GPU: Apple MLX 0.32.4 (macOS 15
build) runs full-precision Kokoro ([Engine/README.md](Engine/README.md)). Verified on the M4 Pro
Mac mini, macOS 27.2.1: engine tests (`verify_gpu.py`, `verify_resume.py`,
`verify_parallel.py` on GPU and forced CPU), frozen-source match, and Debug
Xcode tests (28, 1 expected skip) including an assertion that the sandboxed
helper narrated on the GPU. The frozen helper converted *Speechless* (8.4 h) in
20.7 min, against 72.6 min originally and 45.6 min on the parallel CPU engine;
Claes approved the sound of a full MLX *Speechless*.

Later on 21 November 2026 (uncommitted) the app ships the weights once: the CPU
fallback is now the same MLX model on MLX's CPU device, and the ONNX model,
onnxruntime and kokoro-onnx are gone (tokenizer and trim vendored; phonemes match
a reference recorded from kokoro-onnx). Claes chose this over keeping ONNX after
measurement on the M4 Pro: CPU fallback 5.7–6.0× real time against 13.7× for the
parallel ONNX engine; GPU 33×. GPU and CPU audio agree (duration ratio 1.00,
loudness 0.98, correlation 0.998). The job identity is unchanged, so jobs
interrupted under ONNX builds should resume (asserted by test; no real old job
resumed). Debug app 582 MB, about 400 MB smaller. Verified the same day: engine
tests (`verify_gpu.py`, `verify_resume.py`, `verify_parallel.py` on GPU and
forced CPU), frozen-source match, frozen helper conversions on GPU and CPU,
Debug Xcode tests (28, 1 expected skip) and regenerated notices. MLX peak memory
per chunk: CPU 0.9–1.6 GB, GPU 2.7–3.4 GB.

Not verified: the production sandbox harness (no signing identity in the
terminal), macOS 15.6, an 8 GB Mac, smaller GPUs and listening to a full
CPU-fallback book.

Claes later reported one full conversion and cancelling another. The tested
build and listening satisfaction are unconfirmed. Keep these runs as owner
evidence, with release acceptance still open.

## Next actions

1. Identify or prepare the exact candidate to ship. Match app, converter and
   dependency sources to it using the manifests; verify its automated tests,
   production sandbox behavior, native portability, nested signatures and
   entitlements against [ACCEPTANCE.md](Distribution/ACCEPTANCE.md).
2. Record actual listening and intended phone/player import and playback. Test
   browser quarantine, normal installation and Gatekeeper, and offline use on
   a clean Apple Silicon Mac (ideally at the macOS 15.6 minimum).
3. Obtain specific Apple upload approval; notarize and staple the exact app and
   DMG and verify both. Obtain separate approval for final assets, public
   destination/visibility and publication. The repo remains private.

## Task references

For conversion speed and listening-quality work, see
[PERFORMANCE-PLAN.md](PERFORMANCE-PLAN.md). For preparation and approvals, see [release procedures](Distribution/RELEASE.md).
For source and notices, see [compliance](Distribution/COMPLIANCE.md),
[native dependencies](Distribution/NATIVE-DEPENDENCIES.md) and [rebuilding](Distribution/SOURCE-REBUILD.md).
For dated evidence, see [portable](Verification/Portable/REPORT.md),
[sandbox](Verification/Sandbox/REPORT.md), [artwork](Verification/Artwork/REPORT.md)
and [text/folders](Verification/TextAndFolders/REPORT.md) reports. Earlier
prototype evidence is in the [September report](Verification/REPORT.md). The signed
production harness is required for denial evidence; XCTest grants extra access.
If a Mac App Store release is requested, assess
[Store licensing, updater, privacy and archive gaps](REVIEW-2026-11-05.md).
