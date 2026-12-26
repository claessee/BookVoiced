# BookVoiced handoff

## Current status

Released 1.1.0 is tag `v1.1.0` at `3966b3a` (Apple Silicon, macOS 15.6+, version 1.1.0, build 2). Prior release `v1.0.0` remains at `2e61ae1`.
Original app, narration engine (`Engine/`) and integration code are licensed
under AGPL-3.0-or-later (approved 29 October 2026). Narration runs locally via
Apple MLX 0.32.4 (macOS 15 build) with full-precision Kokoro v1.0 weights
(`Engine/models/`, local and git-ignored) on the Metal GPU with MLX CPU
fallback; ONNX Runtime and `kokoro-onnx` are removed.

### Verified release candidate — 17 December 2026

Release files: `dist/release-v1.1.0/`. The candidate folder
`dist/BookVoiced-20261217-170824-prepare.SF20E8/` now keeps only its logs and
small manifests (duplicate app, DMGs and source archives removed 26 December
2026). Built from clean
commit `3966b3a` (includes `e212431` startup/folder/inspection speedups and
`d0b74e1` MLX compilation, streaming AAC encoding and verified reused-chunk
reporting).

- **Signing and Apple notarization:** Developer ID signed
  (`Developer ID Application: Claes Parflo (7GX5QZJHW2)`), hardened runtime,
  secure timestamps, strict nested signatures and sandbox entitlements verified.
  App submission (`fe22fe9a-450f-4fe1-b43a-2d924b5a1cff`) and DMG submission
  (`963382cf-e21e-47cf-88d7-f84673904eff`) both returned `Accepted` with
  `"issues": null`. Both app and DMG are stapled and validated; Gatekeeper
  (`spctl`) accepted the app, the DMG and the app inside the mounted DMG.
- **Final notarized DMG:** `BookVoiced-1.1.0-arm64.dmg`
  (409 MB; SHA-256 `4f9b192a1b303308e7871222ea27ac84842f4274eb2c0c155ea51cee47aed189`).
- **Matching source assets:** `BookVoiced-source.tar.gz` (1.4 MB, includes
  `Engine/` and vendored licences; sensitive-file scan clean),
  `BookVoiced-dependency-sources.tar.gz` (173 MB, all dependency notices/sources),
  `SOURCE-MANIFEST.json`, `INSTALL.md` and `SHA256SUMS`.
- **Automated and production sandbox checks (M4 Pro, macOS 27.2.1):**
  frozen-source match, bundle portability, strict distribution signatures and
  sandbox entitlements, and production sandbox harness
  (`scripts/verify-sandbox.sh`, all checks passed on the exact notarized app).
  Prior to the version-bump-only commit `3966b3a`, commit `d0b74e1` passed the
  native Xcode test suite (30 passed, 1 expected skip), text-input checks,
  GPU/CPU fallback and resume checks, artwork harness, and local owner
  acceptance.

Remaining unexercised matrix items for 1.1.0 (recorded for completeness, not
blocking owner publication): second-Mac quarantine download test, macOS 15.6
minimum OS test, 8 GB Mac test, and listening to a full CPU-fallback book.

### Public release — 17 December 2026

- `claessee/BookVoiced` is public with GitHub Release
  [v1.1.0](https://github.com/claessee/BookVoiced/releases/tag/v1.1.0)
  (numeric, non-prerelease, latest) holding `BookVoiced-1.1.0-arm64.dmg`,
  both source archives, `SOURCE-MANIFEST.json`, `INSTALL.md` and `SHA256SUMS`.
  All 6 unauthenticated download URLs returned 200 and
  `api.github.com/repos/claessee/BookVoiced/releases/latest` returned `v1.1.0`.
- Commit metadata uses `claes@klarhetstudio.com`. Never commit with Claes's
  private address; this repository's `user.email` is set accordingly. The
  original private repository remains at `claessee/BookVoiced-private-history`
  (private), with a local bundle in `dist/backup-main-before-email-rewrite-20261130.bundle`.
- `klarhetstudio.com/apps/bookvoiced` is live (still pointing to v1.0.0 as of
  30 November 2026 until updated to v1.1.0).

## Next actions

1. Update `klarhetstudio.com/apps/bookvoiced` download, source, dependency-source,
   and `SHA256SUMS` links to `v1.1.0`.
2. Replace the local running ad-hoc build in `/Applications/BookVoiced.app` with
   the notarized `BookVoiced-1.1.0-arm64.dmg` (or via the in-app update check).
3. When Claes chooses, delete `claessee/BookVoiced-private-history`.
4. Optional: fix the "1 files" count wording in the Automatic narration queue
   header.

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
