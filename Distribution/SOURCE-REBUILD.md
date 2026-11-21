# Source, modification and rebuilding

The original app, narration engine and integration code are licensed under
AGPL-3.0-or-later. Dependency licences remain intact. These instructions
accompany the corresponding-source release.

## Layout and full build

Extract the app archive as `BookVoiced/` (it includes the engine in
`BookVoiced/Engine/`) and the dependency archive as `Dependencies/`. Copy `Dependencies/` to the app's
`Distribution/Notices/` (or set the source-directory override below). The generated
source manifests record file hashes, including local changes; a Git commit alone
does not describe an uncommitted release preparation.

Use Apple Silicon, macOS 15.6+, Xcode command-line tools, Python 3.12.14 and the
pinned requirements. A fresh build machine downloads packages/models; the finished
app narrates offline. No owner signing key is needed to make a local modified app.

```sh
cd BookVoiced
scripts/prepare-portable.sh
scripts/build-native-libraries.sh
scripts/build-engine.sh
scripts/build-portable.sh
```

`prepare-portable.sh` installs MLX 0.32.4 from its macOS 15 wheels explicitly
(newer Macs would otherwise receive the macOS 26 build) and contains the exact FFmpeg configure switches, including
static libraries, native AAC, disabled GPL/nonfree features and no network.
`build-native-libraries.sh` records the eSpeak and libsndfile builds. eSpeak's
modifications are the larger `N_PATH_HOME=4096` and a conditional disabling the
unused Sonic download; libsndfile's optional external codecs/MPEG are disabled.
Reapply these local changes to the supplied upstream source when rebuilding.

The model manifest `verified-models.json` records download URLs and SHA-256 hashes
and is included in the source assets. Place those exact files in
`Engine/models/` (the ONNX model, the voices and the two MLX files). Model weights keep Apache-2.0; their attribution
is retained with the dependency sources. Models are not original application code.

## LGPL: libiconv inside the lxml extension

The actual wheel declares static builds with libiconv 1.18, libxml2 2.14.6,
libxslt 1.1.43 and zlib 1.3.2. Those exact archives, lxml 6.1.3's generated C,
`buildlibxml.py`, and the upstream libxslt backport patch are included. The script
below uses that build recipe and applies its patch without installing the result
in the existing runtime. It can also build against modified libiconv source:

```sh
mkdir -p build
export BOOKVOICED_DEPENDENCY_SOURCES="$PWD/../Dependencies/Sources"
build/portable/python/bin/python3 scripts/rebuild-lgpl-lxml.py
# Or supply an unpacked, modified libiconv source directory:
build/portable/python/bin/python3 scripts/rebuild-lgpl-lxml.py /absolute/path/to/modified-libiconv
```

The script retains a new build directory and reports the wheel location. It
builds arm64 with a macOS 15.6 minimum, using the included source archives offline.
It does not claim a byte-identical reproduction of the upstream wheel. Install
the resulting wheel into your own prepared Python using `python3 -m pip install
--force-reinstall --no-deps /path/to/rebuilt.whl`, then rebuild the frozen engine
and app using the full-build steps. This supplies the complete source/rebuild route
for changing statically embedded libiconv; copying a replacement system dylib
cannot change libiconv already embedded in lxml.

## LGPL: FFmpeg and libsndfile

FFmpeg/ffprobe are separate executables made from FFmpeg 8.0.1. The complete source
and build configuration allow modified libraries to be rebuilt and relinked into
those executables; do not rely on dynamic replacement for their static libraries.
Use the existing configure command in `scripts/prepare-portable.sh` on a separate
extraction of the supplied source. Copy the resulting ffmpeg/ffprobe into your own
app's `Contents/MacOS/Tools/`, then re-sign as below. libsndfile is dynamically
loaded: rebuild from the supplied 1.2.2 source with the documented CMake options,
replace it in your prepared runtime's `_soundfile_data/`, rebuild the engine/app.

## Modifying and signing your build

Complete preferred source for the app, engine and integration/build scripts
is supplied with each public release, rather than only compiled objects.
This supports an LGPL 2.1 section 6(a) source/relink route. No additional EULA or
restriction on modification/reverse engineering for debugging library changes is
added. Retain applicable licence and modification notices.

Modifications invalidate the owner's signature/notary ticket. On a local copy:

```sh
scripts/sign-app.sh /absolute/path/to/your/BookVoiced.app
```

This ad-hoc re-signs nested code and preserves sandbox entitlements without
requiring the owner's certificate or private key. For distribution of your build,
use your own Developer ID and notarization. Library validation is not disabled
in the original Developer ID build; replacing a library requires re-signing your
modified copy. Do not disable Gatekeeper to claim original-release acceptance.

## Provenance and source retention

`UPSTREAM-SOURCES.json` and `NATIVE-SOURCES.json` record URLs and hashes. Python's
full archive is pinned and its libpython matched to the install-only runtime.
ONNX Runtime's CPU/CoreML dependency archives use its exact `cmake/deps.txt`
digests; excluded GPU/Windows/web/test inputs are recorded. Permissive components
retain their notices; their collection does not assert bit-for-bit reproduction.
Keep the matching source assets downloadable free beside every released DMG.
