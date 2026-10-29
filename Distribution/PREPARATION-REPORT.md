# Local release preparation — 25 October 2026

Channel: free GitHub Releases. App and dependency functionality preserved. No
original-code licence granted, publication, visibility change or Apple submission.
No changes were made to the separate converter project.

## Candidate and assets

Local candidate: `dist/BookVoiced-20261025-162114-prepare.vGbNs3/`.
The private test DMG is approximately 379 MiB. Separate source assets contain the
native app/build tooling (about 1.6 MiB), external converter (about 21 KiB) and
dependency sources/notices (about 627 MiB). All are below 2 GiB per asset.
PREPARATION.json records pending gates; SOURCE-MANIFEST.json records file hashes;
SHA256SUMS covers the top-level assets. The working application remains installed
as before; the new candidate and harnesses were built separately.

## Verification completed

- Native app Release build succeeded using the preserved frozen engine. No portable
  runtime or narration dependency was replaced or reinstalled.
- Text-input adapter: 3 tests passed.
- Native XCTest: 17 executed, 16 passed, 1 intentionally skipped, 0 failures.
  Covers actual speech preview, conversion and chapters, source/overwrite
  preservation, subprocess delivery/cancellation, text input, watched-folder
  stability/deduplication, queue recovery, collisions and failed-save retry.
- The skipped test concerns unselected-file denial: XCTest injects file access.
  The separately development-signed production sandbox harness passed against an
  isolated copy of this exact candidate, including app/helper denial, preview,
  conversion, overwrite refusal, replacement and cancellation after progress.
- The production artwork harness also passed against an isolated candidate copy:
  fallback preview, converted embedded cover and Finder icon, with sandboxing.
- The private test DMG checksum verified; it mounted read-only and the contained
  app passed strict nested-signature verification. It was then unmounted.
- The notarization upload gate rejected a missing approval flag before any upload.
- Native binary portability, ad-hoc signatures and narrow sandbox/inheritance
  entitlement audits passed on the candidate. The current identity is suitable
  only for a private test; Developer ID/timestamp/notarization remain pending.
- Frozen converter modules, entry point and sandbox adapter match current source
  code objects. Separate source snapshots include file hashes and model provenance.
- eSpeak: all 364 data files reconciled with the pinned source. 350 byte matches;
  14 non-English dictionary differences consist of group ordering with the same
  dictionary sections and rule/phoneme records. Shipped data was not changed.
- lxml 6.1.3 rebuilt offline from supplied generated C with libiconv 1.18,
  libxml2 2.14.6, libxslt 1.1.43, zlib 1.3.2 and the upstream libxslt patch.
  Its isolated wheel imports, parses XML and reports the expected native versions
  and libiconv 0x112. The installed runtime/app was not modified.
- Source snapshot allowlists omit models except their provenance manifest,
  personal media, generated builds, credentials and signing material. Credential
  pattern scanning found no matches in the app/converter source archives.

## Operational notes and remaining limits

The first restricted-shell build could not launch Swift macro plugins because
nested sandboxing was denied; it succeeded with normal Xcode access. This was an
execution-environment limitation, not an application change. Keychain identity
checks likewise require normal access: two Apple Development identities were
visible, with no Developer ID Application identity. Xcode 27.1 is selected.

No Developer ID signature, Apple notarization, Gatekeeper public-download
acceptance, clean second-Mac/offline acceptance or physical listening/phone import
has been claimed. Normal certificates, Keychain authentication and explicitly
approved Apple uploads remain in RELEASE.md. Claes must approve/apply an
original-code licence, approve the public location and approve final publication.
All source archives and release text must be refreshed after those decisions.
