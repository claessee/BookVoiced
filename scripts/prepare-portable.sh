#!/bin/zsh
set -euo pipefail
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT"
[[ "$(uname -m)" == arm64 ]] || { print -u2 'This pinned distribution builds for Apple Silicon.'; exit 1; }
mkdir -p build/portable
if [[ ! -x build/portable/python/bin/python3 ]]; then
  curl --fail --location 'https://github.com/astral-sh/python-build-standalone/releases/download/20260929/cpython-3.12.14%2B20260929-aarch64-apple-darwin-install_only.tar.gz' -o build/portable/python.tar.gz
  tar -xzf build/portable/python.tar.gz -C build/portable
fi
build/portable/python/bin/python3 -m pip install --no-cache-dir -r Distribution/requirements-portable.lock
if [[ ! -x build/portable/ffmpeg-install/bin/ffmpeg ]]; then
  curl --fail --location https://ffmpeg.org/releases/ffmpeg-8.0.1.tar.xz -o build/portable/ffmpeg-8.0.1.tar.xz
  tar -xf build/portable/ffmpeg-8.0.1.tar.xz -C build/portable
  cd build/portable/ffmpeg-8.0.1
  ./configure --prefix="$PWD/../ffmpeg-install" --cc=clang \
    --extra-cflags='-mmacosx-version-min=15.6' --extra-ldflags='-mmacosx-version-min=15.6' \
    --disable-autodetect --disable-everything --disable-doc --disable-debug --disable-network \
    --disable-shared --enable-static --enable-small --enable-ffmpeg --enable-ffprobe \
    --enable-avcodec --enable-avformat --enable-avfilter --enable-swresample \
    --enable-protocol=file,pipe --enable-demuxer=wav,concat,ffmetadata,mov,image2,image2pipe,png_pipe,jpeg_pipe \
    --enable-muxer=wav,ipod,mov,null --enable-decoder=pcm_s16le,aac,png,mjpeg \
    --enable-encoder=pcm_s16le,aac --enable-parser=aac,png,mjpeg \
    --enable-filter=aresample,aformat,anull --enable-bsf=aac_adtstoasc --enable-zlib
  make -j"$(sysctl -n hw.ncpu)"
  make install
fi
