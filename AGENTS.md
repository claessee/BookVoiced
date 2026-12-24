# BookVoiced working instructions

Stay in scope; make routine reversible choices. No subagents unless requested. Batch independent reads; serialize dependent edits and approvals. Search relevant paths only. Preserve work and outputs; no reset, clean, history rewrite or force-push without authorization. Reuse relevant tests and record limits.

Apple Silicon, macOS 15.6+: preserve native menu-bar, manual and watched-folder workflows for local English DRM-free EPUB/text/paste narration into chaptered M4Bs.

## Read by task

- Resuming work or checking status: [HANDOFF.md](HANDOFF.md).
- Product or UI: [PRODUCT scope and limits](PRODUCT.md#scope-and-limits) or the relevant workflow.
- Build or test: [README build](README.md#open-and-build), [tests](README.md#tests) or [sandboxed engine](README.md#sandboxed-engine). Reuse the prepared frozen runtime for packaging and harnesses; use current default `python3` for Python development.
- Release: [release procedures](Distribution/RELEASE.md) and [exact-candidate checks](Distribution/ACCEPTANCE.md).

## Boundaries and invariants

- The project is self-contained. The Python narration engine (extraction, synthesis, recovery, packaging, audio verification) is tracked in [`Engine/`](Engine/README.md); `BOOKVOICED_BACKEND_ROOT` defaults to `$(SRCROOT)/Engine`. Do not depend on any folder outside this repository and do not reimplement the engine in Swift. Model weights in `Engine/models/` stay local and git-ignored; `verified-models.json` records their sources and SHA-256.
- Keep App Sandbox, narrow entitlements, helper inheritance and signing; no broad filesystem or network exceptions. Hold native grants for access, keep inputs immutable, convert inside the container and atomically publish only verified M4Bs through the destination grant. Require explicit overwrite approval; number automatic collisions.
- Keep the shared serial narration lane, persistent deduplication, cancellation, interrupted-job recovery and failed-save retry without resynthesis. Closing the workspace keeps monitoring; quit stops both workers safely and cleans up helper process groups.
- Preserve EPUB covers and local `AudiobookArtwork` fallback: preview matches embedded art; Finder icons are separate. For artwork-only replacement, retain the local original and verify audio and chapter timing are unchanged; do not regenerate speech.
- For production sandbox denial use the separately signed `scripts/verify-sandbox.sh` harness; XCTest injects broader access. Use the [artwork harness](Verification/Artwork/REPORT.md#reproduction-and-limits) when relevant.

## Git and release

Keep GitHub private pending explicit approval. Honor `.gitignore`; keep generated converter copies, runtimes/models, installers, logs, test bundles, snapshots and personal media local. Keep credentials in Keychain/auth tools and out of files/output; never commit secrets or signing keys. Review staged content before commit/push and remote state before changing it; never overwrite unrelated repos. Follow the licence, signing, specific Apple upload, visibility, submission and publication gates in [RELEASE.md](Distribution/RELEASE.md).

Handoff files: follow the global handoff rule (a short snapshot, not a log). Never close an acceptance check because code changed or a build passed.
