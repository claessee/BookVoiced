# BookVoiced automatic artwork verification

Date: 2026-10-24

## Delivered behavior

- Text and EPUB sources without a cover receive a locally rendered 1200 × 1200 PNG with the document title and BookVoiced branding.
- The inspection preview and packaged M4B use the same fallback image. Existing EPUB artwork is preserved.
- Both manual and watched-folder publication apply the embedded image as a Finder custom icon when supported.
- The external converter accepts an optional fallback PNG without replacing source artwork, and verifies expected cover presence before publication. That converter belongs to another project and is not included in this repository.

## Evidence

- Native integration suite: 17 tests executed, 16 passed, one expected skip, zero failures. The skip is the negative sandbox test because Xcode injects additional access into XCTest hosts.
- Adapter suite: three tests passed.
- Integration checks include exact preservation of existing EPUB artwork, matching inspection/output fallback artwork, 1200 × 1200 embedded PNGs, Finder custom-icon flags, automatic publication, collision preservation, and publication retry without re-synthesis.
- Release build succeeded. The sandbox/signature audit checked the app, engine, FFmpeg, and ffprobe with no reported problems.
- The separately signed artwork harness passed actual denial of an unselected input by the app and inherited ffprobe, EPUB conversion, overwrite preservation, cancellation, text fallback-cover creation, embedded-image equality, and Finder custom-icon creation inside the sandbox.
- Short and long document-title cover renders were visually inspected. The Release workspace displayed the generated fallback cover for pasted text.
- An existing local M4B received artwork without narration or audio re-encoding. Before/after compressed-audio SHA-256 values matched, and chapter titles, exact chapter timing, duration, and a full audio decode were verified. A remux changed the representation of the chapter time base while preserving its exact times. A backup was retained locally; the input, output, backup, hashes, logs, and other personal verification artifacts are excluded from Git.

## Reproduction and limits

After placing the model files in `Engine/models/` and building the Release app, run `zsh Verification/Artwork/run-sandbox-check.sh` for the independent sandbox and artwork harness. Ordinary native tests are documented in the root README.

Finder custom icons are filesystem metadata and are additional to the portable embedded artwork. Local verification does not establish iCloud propagation of Finder metadata, phone-player behavior, acceptance on another Mac, public distribution signing, notarization, or App Store release.
