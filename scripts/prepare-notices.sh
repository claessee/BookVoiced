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
build/portable/python/bin/python3 scripts/collect-release-sources.py
build/portable/python/bin/python3 scripts/collect-python-notices.py
build/portable/python/bin/python3 scripts/collect-native-sources.py
cp build/portable/AGPL-3.0.txt Distribution/Notices/AGPL-3.0.txt
cp Distribution/THIRD-PARTY.txt Distribution/Notices/README.txt
cp Distribution/SOURCE-REBUILD.md Distribution/Notices/SOURCE-REBUILD.md
cp Distribution/Notices/Sources/Kokoro-model-card.md Distribution/Notices/Kokoro-model-card.md
cp Distribution/Notices/Sources/Kokoro-voices.md Distribution/Notices/Kokoro-voices.md
