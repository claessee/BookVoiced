# BookVoiced handoff

## Current status

Released 1.0.0 is tag `v1.0.0` at `2e61ae1` (pre-publication ID `5144602`, identical tree `eea98946`): Apple Silicon, macOS 15.6+, version 1.0.0 (build 1).
Original app, narration engine (`Engine/`) and integration code are licensed
under AGPL-3.0-or-later (approved 29 October 2026). Narration runs locally via
Apple MLX 0.32.4 (macOS 15 build) with full-precision Kokoro v1.0 weights
(`Engine/models/`, local and git-ignored) on the Metal GPU with MLX CPU
fallback; ONNX Runtime and `kokoro-onnx` are removed.

### Verified release candidate — 30 November 2026

Candidate: `dist/BookVoiced-20261130-102842-prepare.QcRBjs/` built from clean
commit `5144602e62b55e83c11b0b60c49f29c4ab94f8aa`.

- **Signing and Apple notarization:** Developer ID signed
  (`Developer ID Application: Claes Parflo (7GX5QZJHW2)`), hardened runtime,
  secure timestamps, strict nested signatures and sandbox entitlements verified.
  App submission (`04564354-ad8b-44c3-9828-71d1a0820c60`) and DMG submission
  (`22ef1cea-b6d7-4203-b368-aea45ea0c4e4`) both returned `Accepted` with
  `"issues": null`. Both app and DMG are stapled and validated; Gatekeeper
  (`spctl`) accepted the app, the DMG and the app inside the mounted DMG.
- **Final notarized DMG:** `BookVoiced-arm64-notarized-notarize.UDmpcK.dmg`
  (412 MB; SHA-256 `801e427cf7de6346b55735c5621bbf5b10913e9030f1f3d7e7469e01a7ba46da`).
- **Matching source assets:** `BookVoiced-source.tar.gz` (1.4 MB, includes
  `Engine/` and vendored `LICENSE` files; credential/media scan clean),
  `BookVoiced-dependency-sources.tar.gz` (173 MB, includes `librosa-LICENSE.txt`
  and all dependency notices/sources), `SOURCE-MANIFEST.json`, `INSTALL.md` and
  `SHA256SUMS`.
- **Automated and production sandbox checks (30 November 2026, M4 Pro, macOS 27.2.1):**
  frozen-source match, text-input adapter (3/3), bundle portability, strict
  distribution sandbox entitlements, production sandbox harness
  (`scripts/verify-sandbox.sh`, all checks passed), artwork sandbox harness
  (`Verification/Artwork/run-sandbox-check.sh`, all checks passed), and native
  Xcode test suite (28 executed, 1 expected skip, 0 failures).
- **Second-Mac owner acceptance (30 November 2026, M1 Mac mini):** Claes tested
  the notarized DMG on his M1 Mac mini and confirmed everything worked as
  expected, including manual narration (23-minute book converted in ~2 minutes,
  ~10× real time including overhead) and watched-folder monitoring.

Remaining unexercised matrix items (recorded for completeness, not blocking
owner publication): macOS 15.6 minimum OS test, 8 GB Mac test, and listening to
a full CPU-fallback book.

### Public release — 30 November 2026

- `claessee/BookVoiced` is public with GitHub Release
  [v1.0.0](https://github.com/claessee/BookVoiced/releases/tag/v1.0.0)
  (numeric, non-prerelease, latest) holding `BookVoiced-1.0.0-arm64.dmg`
  (the notarized DMG above, renamed), both source archives,
  `SOURCE-MANIFEST.json`, `INSTALL.md` and a five-file `SHA256SUMS`.
  Unauthenticated downloads returned 200, the downloaded DMG matched
  `801e427c…`, and `api.github.com/…/releases/latest` returned `v1.0.0`.
- Before publication, commit metadata was rewritten from Claes's private
  address to `claes@klarhetstudio.com` (trees unchanged). Never commit with the
  private address; this repository's `user.email` is set accordingly. The
  original private repository was renamed `claessee/BookVoiced-private-history`
  (still private) so old commit IDs cannot be viewed publicly; a local bundle is
  in `dist/backup-main-before-email-rewrite-20261130.bundle`.
- klarhetstudio.com/apps/bookvoiced is live (30 November 2026) with the
  download button, v1.0.0 source and dependency-source links, SHA256SUMS,
  GitHub and AGPL notice; every linked URL returned 200.

## Next actions

1. When Claes chooses, delete `claessee/BookVoiced-private-history`.
2. Optional: retake the Automatic narration screenshot with a neutral inbox
   path and book title; fix the "1 files" count wording in the queue header.

## Task references

For conversion speed and listening-quality work, see
[PERFORMANCE-PLAN.md](PERFORMANCE-PLAN.md). For preparation and approvals, see
[release procedures](Distribution/RELEASE.md) and
[acceptance criteria](Distribution/ACCEPTANCE.md). For source and notices, see
[compliance](Distribution/COMPLIANCE.md),
[native dependencies](Distribution/NATIVE-DEPENDENCIES.md) and
[rebuilding](Distribution/SOURCE-REBUILD.md). For dated evidence, see
[portable](Verification/Portable/REPORT.md),
[sandbox](Verification/Sandbox/REPORT.md),
[artwork](Verification/Artwork/REPORT.md) and
[text/folders](Verification/TextAndFolders/REPORT.md) reports. Earlier
prototype evidence is in the [September report](Verification/REPORT.md). If a
Mac App Store release is ever requested, assess
[Store licensing, updater, privacy and archive gaps](REVIEW-2026-11-05.md).
