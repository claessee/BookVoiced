# Native dependency evidence — 25 October 2026

This supplements DEPENDENCIES.json and the generated NATIVE-SOURCES.json.
Reconcile after dependency changes. Source downloads remain ignored.

| Component | Version / identity | Licence and evidence |
| --- | --- | --- |
| CPython | 3.12.14, python-build-standalone 20260929, arm64 | Python/PSF licence and component licences. collect-python-notices.py recovers full build metadata/notices and requires its libpython to match the installed runtime byte-for-byte. |
| PyInstaller bootloader | 6.22.0, packaging lock | GPL-2.0-or-later with bootloader exception; package also contains Apache-2.0 files. Exception permits distribution of generated applications subject to dependency licences. |
| eSpeak NG | dylib 1.52.0, source commit 4870adfa25b1a32b4361592f1be8a40337c58d6c | GPL-3.0-or-later for core; retain Apache/Unicode and individual data notices. Native rebuild changes and options are in build-native-libraries.sh. All 364 packaged data files reconciled with rebuilt data; see COMPLIANCE.md and ESPEAK-DATA-CORRESPONDENCE.json. |
| libsndfile | 1.2.2 | LGPL-2.1-or-later; external codecs and MPEG disabled by build-native-libraries.sh. |
| FFmpeg / ffprobe | 8.0.1 | LGPL-2.1-or-later. Compiled config has GPL=0, NONFREE=0, VERSION3=0. Native AAC; no x264/x265/FDK-AAC. Static FFmpeg libraries inside subprocess executables. |
| GNU libiconv inside lxml | 1.18 | LGPL-2.1-or-later; `_libiconv_version` is 0x112 in the prepared extension. Defined iconv symbols confirm embedded code, distinct from Apple's system libiconv. |
| libxml2 inside lxml | 2.14.6 | MIT and retained component notices; compiled version/header evidence. |
| libxslt / libexslt inside lxml | 1.1.43 | MIT and retained component notices; compiled version/header evidence. |
| zlib inside lxml | 1.3.2 | Zlib; packaged header evidence. |
| ONNX Runtime | 1.30.0 | MIT plus ThirdPartyNotices.txt. Pinned CPU/CoreML build-input archives and deps.txt retained; excluded platform/test/tool inputs recorded in NATIVE-SOURCES.json. |
| MLX / mlx-metal | 0.32.4, macOS 15 wheels (`macosx_15_0_arm64`), installed explicitly by prepare-portable.sh | MIT (Apple). `libmlx.dylib`, `libjaccl.dylib` and `core.cpython-312-darwin.so` have minos 15.0 and link only Apple system frameworks (Metal, Foundation, QuartzCore, Accelerate); `mlx.metallib` holds the GPU kernels. The macOS 26 wheels pip selects on newer Macs (minos 26.2) must not be shipped. Added 21 November 2026. |
| NumPy extensions | 2.5.3 | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0, with bundled licence files. Current load commands use Apple's Accelerate, not a separately bundled OpenBLAS dylib. |
| cffi backend | 2.1.1 | MIT-0; Apple system libffi appears in native load dependencies. |
| Other CPython extensions | CPython 3.12.14 build | Notices/Python/PYTHON.json records per-extension static libraries/licences. Recovered licence texts include bzip2, expat, libffi, liblzma, libuuid, mpdecimal, OpenSSL, SQLite, Tcl and other build components. This is a superset; inclusion of a notice does not assert the library is shipped. Static-library source versions are collected from the matched build metadata and recorded in NATIVE-SOURCES.json. |
| Apple frameworks / system dylibs | supplied by macOS | Referenced through /System/Library and /usr/lib, not copied third-party distribution payloads. |
| Swift packages | none referenced | App uses Apple SDK frameworks. |

The prepared Python runtime reports OpenSSL 3.5.9 (Apache-2.0), SQLite 3.53.1
(public domain core; retain SQLite/zlib notices), expat 2.8.5 (MIT) and mpdecimal
4.0.0 (BSD-2-Clause). The pinned standalone build source's downloads.json identifies
bzip2 1.0.8 (bzip2-1.0.6 licence), libffi 3.4.8 (MIT), xz 5.8.4 (0BSD),
libuuid 1.0.3 (BSD-3-Clause), ncurses 6.5 (X11), libedit 20240808-3.1
(BSD-3-Clause), and Tcl 9.0.4 (TCL). These build declarations must be reconciled
with frozen-module inclusion; Apple-supplied dynamic libraries are distinct from
statically embedded copies. The full Python metadata includes historical/alternate
OpenSSL notice texts; their presence does not assert OpenSSL 1.1 is shipped.

The upstream lxml wheel declares its native versions and static build settings in
pyproject.toml. The source bundle includes its generated C and the libxslt backport
patch, plus an offline rebuild script accepting modified libiconv source. The
script leaves the functioning app/runtime unchanged. See SOURCE-REBUILD.md and
PREPARATION-REPORT.md for validation and remaining release acceptance.
