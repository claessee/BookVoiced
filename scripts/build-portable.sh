#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
scripts/prepare-portable.sh
scripts/build-native-libraries.sh
scripts/build-engine.sh
scripts/prepare-notices.sh
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES BOOKVOICED_BUNDLE_ENGINE=YES build
APP="$PROJECT/build/DerivedData/Build/Products/Release/BookVoiced.app"
build/portable/python/bin/python3 scripts/audit-bundle.py "$APP" > build/portable/bundle-audit.json
scripts/sign-app.sh "$APP"
mkdir -p dist
DMG="$PROJECT/dist/BookVoiced-$(date +%Y%m%d-%H%M%S)-arm64-private-test.dmg"
scripts/make-dmg.sh "$APP" "$DMG"
/usr/bin/shasum -a 256 "$DMG" > "$DMG.sha256"
print "Private test installer (not Developer ID signed or notarized): $DMG"
