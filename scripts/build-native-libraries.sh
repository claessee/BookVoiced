#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
PYTHON="${BOOKVOICED_PACKAGING_PYTHON:-$PROJECT/build/portable/python/bin/python3}"
CMAKE="$PROJECT/build/portable/python/bin/cmake"
[[ -x "$CMAKE" ]] || { print -u2 'Install the pinned packaging requirements first.'; exit 1; }
cd "$PROJECT"
mkdir -p build/portable/espeak-source build/portable/libsndfile-source
# Download these pinned source archives when preparing a clean packaging machine.
if [[ ! -f build/portable/espeak-ng-source.tar.gz ]]; then
  curl --fail --location https://codeload.github.com/espeak-ng/espeak-ng/tar.gz/4870adfa25b1a32b4361592f1be8a40337c58d6c -o build/portable/espeak-ng-source.tar.gz
fi
if [[ ! -f build/portable/libsndfile-1.2.2.tar.xz ]]; then
  curl --fail --location https://github.com/libsndfile/libsndfile/releases/download/1.2.2/libsndfile-1.2.2.tar.xz -o build/portable/libsndfile-1.2.2.tar.xz
fi
tar -xzf build/portable/espeak-ng-source.tar.gz -C build/portable/espeak-source --strip-components=1
tar -xf build/portable/libsndfile-1.2.2.tar.xz -C build/portable/libsndfile-source --strip-components=1
# Upstream fetches an unused Sonic library unconditionally. Respect our explicit OFF switch.
"$PYTHON" - <<'PATCH'
from pathlib import Path
p = Path('build/portable/espeak-source/cmake/deps.cmake')
s = p.read_text().replace('else()\n  FetchContent_Declare(sonic-git', 'elseif(NOT DEFINED USE_LIBSONIC OR USE_LIBSONIC)\n  FetchContent_Declare(sonic-git')
s = '# BookVoiced modification, 2026-10-25: respect USE_LIBSONIC=OFF; skip unused download.\n' + s
p.write_text(s)
PATCH
"$CMAKE" -S build/portable/espeak-source -B build/portable/espeak-build \
  -DBUILD_SHARED_LIBS=ON -DENABLE_TESTS=OFF -DCOMPILE_INTONATIONS=OFF -DUSE_LIBPCAUDIO=OFF -DUSE_LIBSONIC=OFF -DUSE_MBROLA=OFF -DBUILD_TESTING=OFF \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=15.6 -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_C_FLAGS=-DN_PATH_HOME=4096 -DCMAKE_CXX_FLAGS=-DN_PATH_HOME=4096 \
  -DCMAKE_INSTALL_PREFIX="$PROJECT/build/portable/espeak-install"
"$CMAKE" --build build/portable/espeak-build --parallel 8 --target espeak-ng
cp -L build/portable/espeak-build/src/libespeak-ng/libespeak-ng.dylib \
  "$PROJECT/build/portable/python/lib/python3.12/site-packages/espeakng_loader/libespeak-ng.dylib"
"$CMAKE" -S build/portable/libsndfile-source -B build/portable/libsndfile-build \
  -DBUILD_SHARED_LIBS=ON -DBUILD_TESTING=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DENABLE_EXTERNAL_LIBS=OFF -DENABLE_MPEG=OFF -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.6 -DCMAKE_OSX_ARCHITECTURES=arm64
"$CMAKE" --build build/portable/libsndfile-build --parallel 8 --target sndfile
cp -L build/portable/libsndfile-build/libsndfile.dylib \
  "$PROJECT/build/portable/python/lib/python3.12/site-packages/_soundfile_data/libsndfile_arm64.dylib"
