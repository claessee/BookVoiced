#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
IDENTITY="${BOOKVOICED_SIGNING_IDENTITY:?Set BOOKVOICED_SIGNING_IDENTITY to your Developer ID Application identity}"
PROFILE="${BOOKVOICED_NOTARY_PROFILE:?Set BOOKVOICED_NOTARY_PROFILE to the Keychain profile name}"
[[ "$IDENTITY" == 'Developer ID Application:'* ]] || { print -u2 'Use a Developer ID Application certificate.'; exit 1; }
[[ -f Distribution/Notices/ENGINE-LICENSE.txt ]] || { print -u2 'Prepare the approved source and license bundle first.'; exit 1; }
scripts/prepare-portable.sh
scripts/build-native-libraries.sh
scripts/build-engine.sh
scripts/prepare-notices.sh
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES BOOKVOICED_BUNDLE_ENGINE=YES build
APP="$PROJECT/build/DerivedData/Build/Products/Release/BookVoiced.app"
build/portable/python/bin/python3 scripts/audit-bundle.py "$APP" > build/portable/release-audit.json
scripts/sign-app.sh "$APP" "$IDENTITY"
mkdir -p dist
TOKEN="$(date +%Y%m%d-%H%M%S)"
ZIP="$PROJECT/dist/BookVoiced-$TOKEN-notarization.zip"
DMG="$PROJECT/dist/BookVoiced-$TOKEN-arm64.dmg"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
scripts/make-dmg.sh "$APP" "$DMG"
/usr/bin/codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
/usr/sbin/spctl --assess --type execute --verbose=2 "$APP"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
/usr/bin/shasum -a 256 "$DMG" > "$DMG.sha256"
print "Signed and notarized installer: $DMG"
