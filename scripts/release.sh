#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
PYTHON="$PROJECT/build/portable/python/bin/python3"
ACTION="${1:-prepare}"
[[ -x "$PYTHON" ]] || { print -u2 'Prepare the portable runtime first; see Distribution/RELEASE.md.'; exit 1; }
case "$ACTION" in prepare|sign|notarize|verify) ;; *) print -u2 'Usage: release.sh prepare | sign candidate | notarize candidate --submit-to-apple | verify candidate'; exit 2 ;; esac

update_state() {
  "$PYTHON" - "$CANDIDATE" "$1" "${DMG:-}" <<'PY'
import hashlib, json, sys
from pathlib import Path
root = Path(sys.argv[1])
p = root / 'PREPARATION.json'
d = json.loads(p.read_text()) if p.exists() else {}
d.update(state=sys.argv[2], current_dmg=Path(sys.argv[3]).name,
         original_code_licence='AGPL-3.0-or-later', publication='NOT APPROVED',
         another_mac_acceptance='PENDING', physical_listening='PENDING')
p.write_text(json.dumps(d, indent=2) + '\n')
with (root / 'SHA256SUMS').open('w') as f:
    for item in sorted(root.iterdir()):
        if item.is_file() and item.name != 'SHA256SUMS' and not item.name.startswith('.'):
            f.write(hashlib.sha256(item.read_bytes()).hexdigest() + '  ' + item.name + '\n')
PY
}

if [[ "$ACTION" == prepare ]]; then
  [[ -x build/engine-dist/BookVoicedEngine.app/Contents/MacOS/bookvoiced-engine ]] || { print -u2 'Prepare the frozen engine first.'; exit 1; }
  mkdir -p dist build
  CANDIDATE="$(mktemp -d "$PROJECT/dist/BookVoiced-$(date +%Y%m%d-%H%M%S)-prepare.XXXXXX")"
  mkdir "$CANDIDATE/logs"
  "$PYTHON" scripts/verify-frozen-sources.py > "$CANDIDATE/logs/frozen-source-check.json"
  scripts/prepare-notices.sh > "$CANDIDATE/logs/notices.log" 2>&1
  xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced -configuration Release \
    -destination 'platform=macOS' -derivedDataPath build/ReleasePreparation \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
    BOOKVOICED_BUNDLE_ENGINE=YES build > "$CANDIDATE/logs/build.log" 2>&1
  APP="$CANDIDATE/BookVoiced.app"
  /usr/bin/ditto build/ReleasePreparation/Build/Products/Release/BookVoiced.app "$APP"
  scripts/sign-app.sh "$APP" > "$CANDIDATE/logs/signing-adhoc.log" 2>&1
  "$PYTHON" scripts/audit-bundle.py "$APP" > "$CANDIDATE/logs/portability.json"
  "$PYTHON" scripts/audit-distribution-signatures.py "$APP" > "$CANDIDATE/logs/signatures-adhoc.json"
  "$PYTHON" scripts/package-release-sources.py "$CANDIDATE"
  cp Distribution/INSTALL.md Distribution/RELEASE-NOTES.md "$CANDIDATE/"
  DMG="$CANDIDATE/BookVoiced-arm64-private-test.dmg"
  scripts/make-dmg.sh "$APP" "$DMG" > "$CANDIDATE/logs/dmg.log" 2>&1
  update_state prepared-private-test
  print "Local candidate prepared: $CANDIDATE"
  exit 0
fi

[[ -d "${2:-}" ]] || { print -u2 'Specify the prepared candidate directory.'; exit 2; }
CANDIDATE="$(cd "$2" && pwd)"
APP="$CANDIDATE/BookVoiced.app"
[[ -f "$CANDIDATE/PREPARATION.json" && -d "$APP" ]] || { print -u2 'Not a prepared BookVoiced candidate.'; exit 1; }
DMG="$CANDIDATE/$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["current_dmg"])' "$CANDIDATE/PREPARATION.json")"
if [[ "$ACTION" == verify ]]; then
  scripts/verify-release.sh "$CANDIDATE"
  exit 0
fi
IDENTITY="${BOOKVOICED_SIGNING_IDENTITY:?Set BOOKVOICED_SIGNING_IDENTITY}"
[[ "$IDENTITY" == 'Developer ID Application:'* ]] || { print -u2 'Use a Developer ID Application certificate.'; exit 1; }
ATTEMPT="$(mktemp -d "$CANDIDATE/logs/$ACTION.XXXXXX")"
if [[ "$ACTION" == sign ]]; then
  scripts/sign-app.sh "$APP" "$IDENTITY" > "$ATTEMPT/signing.log" 2>&1
  "$PYTHON" scripts/audit-distribution-signatures.py "$APP" --developer-id > "$ATTEMPT/signatures.json"
  DMG="$CANDIDATE/BookVoiced-arm64-signed-$(basename "$ATTEMPT").dmg"
  scripts/make-dmg.sh "$APP" "$DMG" > "$ATTEMPT/dmg.log" 2>&1
  /usr/bin/codesign --sign "$IDENTITY" --timestamp "$DMG"
  update_state developer-id-signed-not-notarized
  print "Signed locally; no app upload: $DMG"
  exit 0
fi

[[ "${3:-}" == --submit-to-apple && $# == 3 ]] || { print -u2 'No submission: notarize requires --submit-to-apple after Claes approves the specific upload.'; exit 2; }
PROFILE="${BOOKVOICED_NOTARY_PROFILE:?Set BOOKVOICED_NOTARY_PROFILE to the Keychain profile name}"
"$PYTHON" scripts/audit-distribution-signatures.py "$APP" --developer-id > "$ATTEMPT/signatures.json"
"$PYTHON" scripts/audit-sandbox.py "$APP" > "$ATTEMPT/sandbox.json"
submit() {
  local artifact="$1" label="$2" result="$ATTEMPT/$2-result.json"
  # A nonzero exit can still carry a submission ID; preserve its log if possible.
  xcrun notarytool submit "$artifact" --keychain-profile "$PROFILE" --wait \
    --output-format json > "$result" || true
  local submission
  submission="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$result")"
  xcrun notarytool log "$submission" "$ATTEMPT/$label-notary-log.json" --keychain-profile "$PROFILE"
  "$PYTHON" - "$result" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
if d.get('status') != 'Accepted':
    raise SystemExit('Notarization not accepted; inspect saved result and notary log.')
PY
}
ZIP="$ATTEMPT/BookVoiced-notarization.zip"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"
submit "$ZIP" app
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
DMG="$CANDIDATE/BookVoiced-arm64-notarized-$(basename "$ATTEMPT").dmg"
scripts/make-dmg.sh "$APP" "$DMG" > "$ATTEMPT/dmg.log" 2>&1
/usr/bin/codesign --sign "$IDENTITY" --timestamp "$DMG"
submit "$DMG" dmg
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
# Gatekeeper checks must pass before recording the candidate as notarized.
/usr/sbin/spctl --assess --type execute --verbose=2 "$APP"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
update_state notarized-awaiting-final-acceptance-and-approval
scripts/verify-release.sh "$CANDIDATE"
print "Notarized locally, not published: $DMG"
