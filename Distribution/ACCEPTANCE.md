# Release acceptance

Run against the exact release candidate and retain evidence locally.

- Automated: text adapter checks; native test suite including actual speech, chapters, artwork, queue/deduplication, collisions, failed publication retry and recovery; native portability audit; every nested signature, runtime flag, timestamp and sandbox entitlement.
- Production sandbox harness: app/helper denial of unselected files, actual preview/conversion, cancellation, overwrite refusal and artwork. XCTest's injected file access does not prove production sandbox denial.
- After approved Apple uploads: app and DMG status Accepted; notary logs reviewed; both tickets stapled/validated; Gatekeeper accepts the app and DMG; verify the app inside the mounted DMG; regenerate checksums after stapling.
- Another Mac: browser download/quarantine, drag-to-Applications installation, normal Gatekeeper first launch, offline operation without Python/Homebrew, covered EPUB with chapters, text/paste, preview, cancellation/resume, watched-folder conversion, relaunch deduplication, numbered collisions, failed-save retry, preserved input and Finder icon.
- Listen to the M4B; inspect chapters and embedded artwork; try the intended phone/player import. Record hardware, OS/player and limitations.
- Compliance: explicitly approved original-code licences applied; source snapshots match built code; source/notices and rebuild instructions included; assets contain no personal inputs, credentials or signing keys; links/checksums resolve.
- Claes approves the final asset list, release text and public destination before publication. No repository script publishes automatically.

Local build/tests do not complete another-Mac, listening, notarization or publication acceptance. See RELEASE.md for responsibilities and approval gates.
