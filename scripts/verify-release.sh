#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CANDIDATE="${1:?Usage: verify-release.sh candidate-directory}"
PYTHON="$PROJECT/build/portable/python/bin/python3"
APP="$CANDIDATE/BookVoiced.app"
DMG="$CANDIDATE/$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["current_dmg"])' "$CANDIDATE/PREPARATION.json")"
"$PYTHON" "$PROJECT/scripts/audit-bundle.py" "$APP" > /dev/null
"$PYTHON" "$PROJECT/scripts/audit-sandbox.py" "$APP" > /dev/null
"$PYTHON" "$PROJECT/scripts/audit-distribution-signatures.py" "$APP" --developer-id > /dev/null
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"
/usr/sbin/spctl --assess --type execute --verbose=2 "$APP"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
(cd "$CANDIDATE" && /usr/bin/shasum -a 256 -c SHA256SUMS)
MOUNT="$(mktemp -d "$PROJECT/build/release-mount.XXXXXX")"
trap '/usr/bin/hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; rmdir "$MOUNT" 2>/dev/null || true' EXIT
/usr/bin/hdiutil attach "$DMG" -readonly -nobrowse -mountpoint "$MOUNT" > /dev/null
/usr/bin/codesign --verify --deep --strict "$MOUNT/BookVoiced.app"
xcrun stapler validate "$MOUNT/BookVoiced.app"
/usr/sbin/spctl --assess --type execute --verbose=2 "$MOUNT/BookVoiced.app"
print 'Signature, tickets, Gatekeeper, DMG contents and asset checksums verified.'
