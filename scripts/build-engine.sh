#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND="${BOOKVOICED_BACKEND_ROOT:-$PROJECT/Engine}"
PYTHON="${BOOKVOICED_PACKAGING_PYTHON:-$PROJECT/build/portable/python/bin/python3}"
[[ -x "$PYTHON" ]] || { print -u2 'Run scripts/prepare-portable.sh first.'; exit 1; }
export BOOKVOICED_BACKEND_ROOT="$BACKEND"
cd "$PROJECT"
export PYINSTALLER_CONFIG_DIR="$PROJECT/build/engine-cache"
"$PYTHON" -m PyInstaller --noconfirm --clean \
  --distpath build/engine-dist --workpath build/engine-work scripts/engine.spec
# MLX is installed from its macOS 15 wheels (see prepare-portable.sh); record versions, not local wheel paths.
"$PYTHON" -m pip freeze | sed -E 's/^(mlx|mlx-metal) @ file:.*\/(mlx|mlx_metal)-([0-9.]+)-.*$/\1==\3/' > Distribution/requirements-portable.lock
