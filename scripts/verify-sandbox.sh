#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
mkdir -p Verification/Sandbox
if [[ -n "${1:-}" ]]; then
  APP="$1"
else
  scripts/build-engine.sh > Verification/Sandbox/build-engine.log 2>&1
  xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced -configuration Release \
    -destination 'platform=macOS' -derivedDataPath build/SandboxDerivedData build \
    > Verification/Sandbox/build-release.log 2>&1
  APP="$PROJECT/build/SandboxDerivedData/Build/Products/Release/BookVoiced.app"
fi
python3 scripts/audit-sandbox.py "$APP" --development > Verification/Sandbox/audit-release.json
WORK="$(mktemp -d "$PROJECT/build/release-sandbox.XXXXXX")"
HARNESS="$WORK/SandboxHarness.app"
SIGNATURE=$(/usr/bin/codesign -dv --verbose=4 "$APP" 2>&1)
ditto "$APP" "$HARNESS"
mkdir -p "$HARNESS/Contents/Resources/TestFixtures"
build/portable/python/bin/python3 scripts/create-portable-fixture.py
cp build/portable/covered-fixture.epub "$HARNESS/Contents/Resources/TestFixtures/"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier studio.klarhet.bookvoiced.sandbox-verification.$(basename "$WORK")" "$HARNESS/Contents/Info.plist"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.6 \
  -module-cache-path build/HarnessModuleCache \
  BookVoiced/Services/EngineConfiguration.swift BookVoiced/Services/ConverterSession.swift \
  BookVoiced/Services/NarrationEngine.swift \
  BookVoiced/Services/TextFileSupport.swift \
  BookVoiced/Services/AudiobookArtwork.swift \
  BookVoiced/Models/ConverterEvent.swift BookVoiced/Models/BookVoicedModel.swift \
  "$PROJECT/Verification/Sandbox/SandboxHarness.swift" \
  -o "$HARNESS/Contents/MacOS/BookVoiced" > Verification/Sandbox/harness-build.log 2>&1
# Use the same development certificate selected by Xcode, unless explicitly overridden.
IDENTITY="${BOOKVOICED_SIGNING_IDENTITY:-$(print -r -- "$SIGNATURE" | sed -n 's/^Authority=//p' | head -n 1)}"
[[ -n "$IDENTITY" ]] || { print -u2 'No signing identity found'; exit 1; }
scripts/sign-app.sh "$HARNESS" "$IDENTITY" > Verification/Sandbox/harness-signing.log 2>&1
python3 scripts/audit-sandbox.py "$HARNESS" > Verification/Sandbox/audit-harness.json
"$HARNESS/Contents/MacOS/BookVoiced" > Verification/Sandbox/harness.log 2>&1
cat Verification/Sandbox/harness.log
