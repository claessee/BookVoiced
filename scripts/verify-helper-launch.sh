#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?Usage: verify-helper-launch.sh BookVoiced.app signing-identity}"
IDENTITY="${2:?Use an identity from the same team as the existing helpers}"
mkdir -p "$PROJECT/build"
WORK="$(mktemp -d "$PROJECT/build/helper-launch.XXXXXX")"
PROBE="$WORK/HelperLaunchProbe.app"
mkdir -p "$PROBE/Contents/MacOS/Tools"
cp "$APP/Contents/MacOS/Tools/ffmpeg" "$APP/Contents/MacOS/Tools/ffprobe" "$PROBE/Contents/MacOS/Tools/"
cat > "$PROBE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>studio.klarhet.bookvoiced.helper-launch-probe</string>
<key>CFBundleExecutable</key><string>HelperLaunchProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -target arm64-apple-macos15.6 \
  -module-cache-path "$PROJECT/build/ProbeModuleCache" \
  "$PROJECT/scripts/HelperLaunchProbe.swift" -o "$PROBE/Contents/MacOS/HelperLaunchProbe"
codesign --force --sign "$IDENTITY" --options runtime \
  --entitlements "$PROJECT/BookVoiced/Resources/BookVoiced.entitlements" "$PROBE"
codesign --verify --deep --strict "$PROBE"
"$PROBE/Contents/MacOS/HelperLaunchProbe"
print "Preserved isolated probe at $PROBE"
