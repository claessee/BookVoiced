#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?Usage: make-dmg.sh App.app Output.dmg}"
OUTPUT="${2:?Specify the DMG output path}"
[[ ! -e "$OUTPUT" ]] || { print -u2 "Output exists: $OUTPUT"; exit 1; }
STAGING="$(mktemp -d "$PROJECT/build/dmg-stage.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
/usr/bin/ditto "$APP" "$STAGING/BookVoiced.app"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/Install.txt" <<'TXT'
BookVoiced — macOS 15.6 or later, Apple Silicon

Drag BookVoiced to Applications, then open it.
Python, FFmpeg, and the 28 English voices are included. No Terminal setup or account is required.
Previews and resumable jobs stay in the app's macOS sandbox container.
Choose Licences and Sources from the menu to read dependency notices.
Matching app (including engine) and dependency source archives accompany the DMG on the same release.
TXT
/usr/bin/ditto "$PROJECT/Distribution/INSTALL.md" "$STAGING/Install.md"
/usr/bin/hdiutil create -volname BookVoiced -srcfolder "$STAGING" -format UDZO "$OUTPUT"
