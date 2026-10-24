#!/bin/zsh
set -euo pipefail
APP="${1:?Usage: sign-app.sh App.app [identity]}"
IDENTITY="${2:--}"
MODE="${3:-all}"
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER_ENTITLEMENTS="$PROJECT/BookVoiced/Resources/Helper.entitlements"
APP_ENTITLEMENTS="$PROJECT/BookVoiced/Resources/BookVoiced.entitlements"
FLAGS=(--force --sign "$IDENTITY")
# Ad-hoc code has no Team ID, so hardened library validation cannot authorize its dylibs.
if [[ "$IDENTITY" != - ]]; then FLAGS+=(--options runtime --timestamp); fi
# Sign actual Mach-O files from the inside out, then framework bundles and app.
while IFS= read -r -d '' FILE; do
  if /usr/bin/file -b "$FILE" | /usr/bin/grep -q 'Mach-O'; then
    # Signing a main executable also signs its containing app; handle those last.
    [[ "$FILE" == */Contents/MacOS/bookvoiced-engine || "$FILE" == "$APP/Contents/MacOS/BookVoiced" ]] && continue
    if /usr/bin/file -b "$FILE" | /usr/bin/grep -q 'executable'; then
      /usr/bin/codesign "${FLAGS[@]}" --entitlements "$HELPER_ENTITLEMENTS" "$FILE"
    else
      /usr/bin/codesign "${FLAGS[@]}" "$FILE"
    fi
  fi
done < <(/usr/bin/find "$APP/Contents" -type f -print0)
while IFS= read -r -d '' FRAMEWORK; do
  /usr/bin/codesign "${FLAGS[@]}" "$FRAMEWORK"
done < <(/usr/bin/find "$APP/Contents" -depth -type d -name '*.framework' -print0)
while IFS= read -r -d '' HELPER; do
  /usr/bin/codesign "${FLAGS[@]}" --entitlements "$HELPER_ENTITLEMENTS" "$HELPER"
done < <(/usr/bin/find "$APP/Contents" -depth -type d -name '*.app' -print0)
[[ "$MODE" == nested-only ]] && exit 0
/usr/bin/codesign "${FLAGS[@]}" --entitlements "$APP_ENTITLEMENTS" "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/python3 "$PROJECT/scripts/audit-sandbox.py" "$APP"
