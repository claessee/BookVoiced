#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="${BOOKVOICED_BACKEND_ROOT:-$(cd "$PROJECT/../../epub-to-m4b" && pwd)}"
cd "$PROJECT"
xcodebuild -project BookVoiced.xcodeproj -scheme BookVoiced -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  BOOKVOICED_BACKEND_ROOT="$ENGINE" build
open build/DerivedData/Build/Products/Release/BookVoiced.app
