#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
fetch() {
  [[ -f "build/portable/$2" ]] || curl --fail --location "$1" -o "build/portable/$2"
}
fetch https://codeload.github.com/thewh1teagle/espeakng-loader/tar.gz/0ddc87adf77e5850d7eeb542ac8a87d421b64daa espeak-loader-source.tar.gz
fetch https://raw.githubusercontent.com/thewh1teagle/espeakng-loader/0ddc87adf77e5850d7eeb542ac8a87d421b64daa/LICENSE espeak-loader-license.txt
fetch https://codeload.github.com/bastibe/python-soundfile/tar.gz/refs/tags/0.14.0 soundfile-source.tar.gz
fetch https://www.gnu.org/licenses/gpl-3.0.txt GPL-3.0.txt
fetch https://www.gnu.org/licenses/agpl-3.0.txt AGPL-3.0.txt
fetch https://www.apache.org/licenses/LICENSE-2.0.txt Kokoro-LICENSE.txt
build/portable/python/bin/python3 scripts/collect-notices.py
if [[ -f Distribution/engine-license-approval.md ]]; then
  cp build/portable/AGPL-3.0.txt Distribution/Notices/ENGINE-LICENSE.txt
  build/portable/python/bin/python3 - <<'PY'
from pathlib import Path
import tarfile
project = Path.cwd()
backend = (project / '../../epub-to-m4b').resolve()
with tarfile.open('Distribution/Notices/Sources/bookvoiced-converter-source.tar.gz', 'w:gz') as t:
    t.add(backend / 'src', arcname='epub-to-m4b/src', filter=lambda i: None if '__pycache__' in i.name else i)
    t.add(backend / 'pyproject.toml', arcname='epub-to-m4b/pyproject.toml')
    t.add(project / 'Distribution/Notices/ENGINE-LICENSE.txt', arcname='epub-to-m4b/LICENSE.txt')
    t.add(project / 'Distribution/requirements-portable.lock', arcname='requirements-portable.lock')
    t.add(project / 'scripts', arcname='scripts')
PY
fi
