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
