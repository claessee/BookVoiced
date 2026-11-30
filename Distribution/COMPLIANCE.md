# GitHub distribution compliance — 25 October 2026

## Decision and current approval boundary

BookVoiced will be distributed free through GitHub Releases. Preserve the working
application and all existing dependencies. Replacement-library and Store-channel
investigations are closed. No public release, repository visibility change or Apple submission is authorized
by preparation.

Claes approved AGPL-3.0-or-later on 29 October 2026 for the original app,
narration engine and integration code. Upstream licences remain intact.
The process boundary between Swift and Python is not being used to justify a
proprietary exception. Since 21 November 2026 the engine source is part of this
repository (`Engine/`) and ships in the app source asset.

## Existing stack and obligations

- EbookLib: AGPL-3.0-or-later; phonemizer and in-process eSpeak NG: GPL-3.0-or-later.
  Include complete matching preferred source, modifications and build/integration
  scripts, retaining notices and licence texts. The AGPL/GPL combined-code route
  uses the owner's approved compatible original-code grant.
- FFmpeg/ffprobe and libsndfile: LGPL-2.1-or-later. FFmpeg uses static libraries
  inside separate executables; complete executable source and configure commands
  permit rebuilding/relinking. libsndfile is a separate dynamically loaded library.
- GNU libiconv 1.18 is embedded statically in lxml. Its source, lxml's generated C,
  native dependency sources, upstream patch and rebuild script support the LGPL
  2.1 section 6(a) complete-source route, with the approved original-code licence.
  Do not impose restrictions on modification or reverse engineering needed to
  debug LGPL-library modifications. Modified local copies can be re-signed ad hoc.
- Other dependencies retain their own terms; PyInstaller's shipped bootloader
  includes its GPL exception. Kokoro model weights retain Apache-2.0.

Free price does not remove these obligations. Publish version-matched source
assets free beside the DMG, not merely a floating repository branch or third-party
links. GitHub's automatic source ZIP omits the model weights and collected dependencies.

## Completed source preparation

The collectors preserve exact installed dependency metadata/licences, full PyPI
source distributions, eSpeak/libsnfile/FFmpeg source and local build modifications,
lxml's exact native inputs and upstream patch, CPython/standalone build sources,
model attribution and pinned native runtime inputs. UPSTREAM-SOURCES.json and
NATIVE-SOURCES.json record URLs and digests. Source archives remain local/ignored.

Python full-archive metadata is recovered only after digest verification and a
byte-for-byte libpython match to the prepared install-only runtime. Native-source
collection follows its static-library metadata and the actual frozen file set.
This records source/build provenance without claiming byte-identical upstream
wheel builds. ONNX Runtime and kokoro-onnx are no longer shipped (removed 21
November 2026); their collected inputs are not needed.

The existing frozen engine's converter modules, integration entry point and
sandbox adapter are compared as Python code objects with their current preferred
source before release preparation. Changed source fails the check and requires
rebuilding that engine. Separate app, converter and dependency archives contain
per-file hashes. Only source allowlists are packaged; models, personal inputs,
outputs, credentials and signing material remain excluded.

All 364 shipped eSpeak data files were regenerated from commit
4870adfa25b1a32b4361592f1be8a40337c58d6c. 350 match byte-for-byte. The other 14
non-English dictionaries have identical dictionary sections and the same complete
rule/phoneme record multisets; equal-name group ordering differs. Upstream sorts
those groups using allocation addresses (compiledict.c, rgroup_sorter). The check
records this provenance distinction; it does not claim other-language behavioral
acceptance. English data matches byte-for-byte. No shipped data was replaced.

SOURCE-REBUILD.md explains the original full build, modifications, LGPL rebuilding,
local re-signing and source retention. Licences and Sources in the app menu opens
the bundled notice. Large source archives are separate release assets.

## Remaining gates

1. Regenerate version-matched app, converter and dependency source assets.
2. Review source/archive file manifests and final asset contents; complete the
   final app checks, Developer ID signing, specifically approved notarization,
   clean-Mac/offline/listening acceptance and publication approval in RELEASE.md.
3. Make all corresponding source assets freely downloadable beside every released
   binary and retain them with that release. Approve the public destination first.

## Kokoro attribution

Voices: voices-v1.0.bin from thewh1teagle/kokoro-onnx, model-files-v1.1. The
app's verified-models.json records exact URLs and SHA-256s. The file contains 54
voice entries; the app exposes 28 English voices. Licence: Apache-2.0. Retain the
Apache licence and upstream model card/voice description collected under
Notices/Sources.

Narration (GPU, and CPU as fallback, since 21 November 2026) uses the Kokoro v1.0
weights in full precision, converted for Apple MLX: kokoro-v1_0.safetensors and config.json from
mlx-community/Kokoro-82M-bf16 at revision a71e4d38b236d968966a2002c4c895dbd12b1c3c
(all 548 tensors are float32 despite the repository name), shipped as
kokoro-v1_0-mlx.safetensors and kokoro-v1_0-mlx-config.json with SHA-256s in
verified-models.json. Same Apache-2.0 model licence. MLX and mlx-metal 0.32.4 are
MIT (Apple). The Kokoro model code in Engine/src/epub_to_m4b/mlx_kokoro/ is adapted
from mlx-audio 0.6.7 (MIT, Copyright (c) 2024 Prince Canuma); its licence is kept
beside the code and as Notices/mlx-audio-Kokoro-LICENSE.txt. The phonemizer
wrapper (Engine/src/epub_to_m4b/kokoro_text.py) and edge trim (trim.py, itself from
librosa, ISC) are adapted from kokoro-onnx 0.6.1 (MIT, Copyright (c) 2025
github.com/thewh1teagle); those licences are kept as Engine/src/epub_to_m4b/KOKORO-ONNX-LICENSE,
Engine/src/epub_to_m4b/LIBROSA-LICENSE, Notices/kokoro-onnx-LICENSE.txt and
Notices/librosa-LICENSE.txt. The earlier ONNX model is no longer shipped.

The upstream model card credits Koniwa (tnc, CC BY 3.0, less than one hour) and
SIWIS (CC BY 4.0, less than eleven hours) as training data. Preserve its attribution
and links. These are training-data acknowledgements, not evidence that the model
weights are relicensed under CC-BY or that those datasets are shipped by this app.
No separate per-voice noncommercial condition was identified in the reviewed
upstream documentation. Do not claim independent clearance of all training data.

Upstream: https://huggingface.co/hexgrad/Kokoro-82M,
https://github.com/thewh1teagle/kokoro-onnx, https://github.com/ml-explore/mlx and
https://github.com/Blaizzy/mlx-audio.

## Reference terms

[GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html),
[GNU AGPL v3](https://www.gnu.org/licenses/agpl-3.0.html),
[GNU LGPL 2.1](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html),
and the original licence texts collected from the shipped dependencies.
See SOURCE-REBUILD.md and the generated manifests for technical evidence.
