# BookVoiced 1.0.0 — release preparation

Free local English narration for DRM-free EPUBs, text files and pasted text.
Apple Silicon; macOS 15.6 or later. Includes the local engine and 28 voices.
Manual and watched-folder narration, chaptered M4B output, preserved EPUB covers
and local fallback artwork. No Python/Homebrew installation or narration account.

## Assets to publish together after approval

- Final Developer ID signed, notarized and stapled `BookVoiced-arm64-….dmg`.
- `BookVoiced-source.tar.gz`: native app, build scripts, tests and documentation.
- `BookVoiced-converter-source.tar.gz`: separate converter matching the engine.
- `BookVoiced-dependency-sources.tar.gz`: dependency source archives and notices.
- `SOURCE-MANIFEST.json`, `SHA256SUMS` and `INSTALL.md`.

The public release destination is https://github.com/claessee/BookVoiced/releases.
Link each source asset directly here when the final release is published.
Source downloads must remain free and version matched. GitHub's automatic source
ZIP does not include the separate converter or dependency sources.

## Pending before publication

Final matching source-asset review, approved Apple
notarization, final sandbox tests, another-Mac/offline/listening acceptance, final
source/asset review, and Claes's approval of the public destination and publication.
This draft grants no licence and records no public release.
