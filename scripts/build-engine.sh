#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND="${BOOKVOICED_BACKEND_ROOT:-$PROJECT/../../epub-to-m4b}"
PYTHON="${BOOKVOICED_PACKAGING_PYTHON:-$PROJECT/build/portable/python/bin/python3}"
[[ -x "$PYTHON" ]] || { print -u2 'Run scripts/prepare-portable.sh first.'; exit 1; }
export BOOKVOICED_BACKEND_ROOT="$BACKEND"
cd "$PROJECT"
export PYINSTALLER_CONFIG_DIR="$PROJECT/build/engine-cache"
"$PYTHON" -m PyInstaller --noconfirm --clean \
  --distpath build/engine-dist --workpath build/engine-work scripts/engine.spec
"$PYTHON" -m pip freeze > Distribution/requirements-portable.lock
