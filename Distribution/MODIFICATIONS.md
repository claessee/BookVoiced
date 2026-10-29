# Dependency modifications and build settings

Retain this record with the corresponding source release.

- **eSpeak NG**, source commit 4870adfa25b1a32b4361592f1be8a40337c58d6c:
  the BookVoiced build changes `cmake/deps.cmake` so `USE_LIBSONIC=OFF` avoids
  downloading the unused Sonic library. `build-native-libraries.sh` applies the
  patch and inserts a prominent dated comment in the generated modified file.
  The build also sets `N_PATH_HOME=4096` through C/C++ compiler definitions to
  support macOS sandbox-container paths. Source archives retain the original
  upstream bytes; this build script supplies the modification. Native recipe
  prepared September 2026; explicit generated-file notice added 25 October 2026.
- **libsndfile 1.2.2**: no source changes; shared build, external codecs/MPEG,
  programs, examples and tests disabled as recorded in the CMake command.
- **FFmpeg 8.0.1**: no source changes; the supplied configure command records the
  static AAC/file-only build. GPL, nonfree and version3 features remain disabled.
- **lxml 6.1.3**: retain upstream's own `libxslt-1.1.43-backport1.patch`. The
  isolated LGPL rebuild helper substitutes validated local source paths for
  network lookups in the running build process. It does not patch the shipped
  lxml extension or replace the application's installed dependencies.
- **Python packages, CPython and ONNX Runtime**: retain their upstream source and
  licences. Freezing, signing and packaging do not change those source files.
  BookVoiced's sandbox adapter and JSONL entry point are supplied as integration
  source; the owner approved AGPL-3.0-or-later on 29 October 2026.

App/converter sources and integration scripts carry the original-code licence
approved by Claes on 29 October 2026.
