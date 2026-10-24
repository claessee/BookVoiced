#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$PROJECT"
APP="$PROJECT/build/DerivedData/Build/Products/Release/BookVoiced.app"
HARNESS="$PROJECT/build/ArtworkSandboxHarness.app"
SIGNATURE=$(/usr/bin/codesign -dv --verbose=4 "$APP" 2>&1)
SIGNING_TEAM=$(print -r -- "$SIGNATURE" | sed -n 's/^TeamIdentifier=//p')
IDENTITY=$(print -r -- "$SIGNATURE" | sed -n 's/^Authority=//p' | head -n 1)
[[ -n "$SIGNING_TEAM" && -n "$IDENTITY" ]]
ditto "$APP" "$HARNESS"
mkdir -p "$HARNESS/Contents/Resources/TestFixtures"
cp build/portable/covered-fixture.epub "$HARNESS/Contents/Resources/TestFixtures/"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier studio.klarhet.bookvoiced.artwork-verification.${SIGNING_TEAM:l}" "$HARNESS/Contents/Info.plist"
xcrun swiftc -parse-as-library -target arm64-apple-macos15.6 \
  -module-cache-path build/ArtworkHarnessModuleCache \
  BookVoiced/Services/EngineConfiguration.swift BookVoiced/Services/ConverterSession.swift \
  BookVoiced/Services/TextFileSupport.swift BookVoiced/Services/AudiobookArtwork.swift \
  BookVoiced/Models/ConverterEvent.swift BookVoiced/Models/BookVoicedModel.swift \
  "$PROJECT/Verification/Artwork/ArtworkSandboxHarness.swift" \
  -o "$HARNESS/Contents/MacOS/BookVoiced" > Verification/Artwork/harness-build.log 2>&1
scripts/sign-app.sh "$HARNESS" "$IDENTITY" > Verification/Artwork/harness-signing.log 2>&1
build/portable/python/bin/python3 scripts/audit-sandbox.py "$HARNESS" > Verification/Artwork/audit-harness.json
"$HARNESS/Contents/MacOS/BookVoiced" > Verification/Artwork/harness.log 2>&1
cat Verification/Artwork/harness.log
