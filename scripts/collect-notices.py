"""Collect distribution notices from the exact installed dependency versions."""
from pathlib import Path
import importlib.metadata as metadata
import shutil
import json
import tarfile

project = Path(__file__).resolve().parents[1]
output = project / 'Distribution/Notices'
output.mkdir(parents=True, exist_ok=True)
(output / 'Sources').mkdir(parents=True, exist_ok=True)
packages = []
for distribution in metadata.distributions():
    name = distribution.metadata['Name']
    # The PyInstaller bootloader is shipped, including its GPL bootloader exception.
    if name.lower() in {'pip', 'pyinstaller-hooks-contrib', 'setuptools', 'altgraph', 'macholib', 'cmake'}:
        continue
    target = output / 'Dependencies' / name
    target.mkdir(parents=True, exist_ok=True)
    (target / 'METADATA.txt').write_text(distribution.read_text('METADATA') or distribution.read_text('PKG-INFO') or '')
    for item in distribution.files or []:
        if (Path(str(item)).suffix not in {'.py', '.pyc'}
                and any(word in str(item).lower() for word in ('license', 'copying', 'copyright', 'notice', 'authors'))
                and distribution.locate_file(item).is_file()):
            destination = target / str(item).replace('/', '__')
            shutil.copyfile(distribution.locate_file(item), destination)
    packages.append({'name': name, 'version': distribution.version})
(output / 'DEPENDENCIES.json').write_text(json.dumps(packages, indent=2) + '\n')
# The frozen executable uses CPython from python-build-standalone.
licenses = project / 'build/portable/python/licenses'
if licenses.exists():
    shutil.copytree(licenses, output / 'Python', dirs_exist_ok=True)
for original, destination in (
    ('ffmpeg-8.0.1.tar.xz', 'ffmpeg-8.0.1.tar.xz'),
    ('espeak-ng-source.tar.gz', 'espeak-ng-4870adfa.tar.gz'),
    ('espeak-loader-source.tar.gz', 'espeakng-loader-0.2.4.tar.gz'),
    ('soundfile-source.tar.gz', 'soundfile-0.14.0.tar.gz'),
    ('libsndfile-1.2.2.tar.xz', 'libsndfile-1.2.2.tar.xz'),
):
    shutil.copyfile(project / 'build/portable' / original, output / 'Sources' / destination)
shutil.copyfile(project / 'Distribution/COMPLIANCE.md', output / 'COMPLIANCE.md')
shutil.copyfile(project / 'Distribution/NATIVE-DEPENDENCIES.md', output / 'NATIVE-DEPENDENCIES.md')
shutil.copyfile(project / 'build/portable/espeak-loader-license.txt', output / 'espeakng-loader-LICENSE.txt')
shutil.copyfile(project / 'build/portable/GPL-3.0.txt', output / 'eSpeak-GPL-3.0.txt')
shutil.copyfile(project / 'build/portable/Kokoro-LICENSE.txt', output / 'Kokoro-LICENSE.txt')
# Kokoro's GPU model code is adapted from mlx-audio (MIT) and ships inside the engine.
shutil.copyfile(project / 'Engine/src/epub_to_m4b/mlx_kokoro/LICENSE', output / 'mlx-audio-Kokoro-LICENSE.txt')
# The phonemizer wrapper and edge trim are adapted from kokoro-onnx (MIT) and librosa (ISC) and ship inside the engine.
shutil.copyfile(project / 'Engine/src/epub_to_m4b/KOKORO-ONNX-LICENSE', output / 'kokoro-onnx-LICENSE.txt')
shutil.copyfile(project / 'Engine/src/epub_to_m4b/LIBROSA-LICENSE', output / 'librosa-LICENSE.txt')
shutil.copyfile(project / 'build/portable/ffmpeg-8.0.1/COPYING.LGPLv2.1', output / 'FFmpeg-LGPL-2.1.txt')
shutil.copyfile(project / 'scripts/prepare-portable.sh', output / 'Sources/build-ffmpeg.sh')
shutil.copyfile(project / 'build/portable/python/lib/python3.12/LICENSE.txt', output / 'Python-LICENSE.txt')
shutil.copyfile(project / 'scripts/build-native-libraries.sh', output / 'Sources/build-native-libraries.sh')
# Readable Python dependency source, separate from the executable's bytecode.
with tarfile.open(output / 'Sources/python-speech-source.tar.gz', 'w:gz') as archive:
    for name in ('ebooklib', 'phonemizer', 'espeakng_loader'):
        distribution = metadata.distribution(name.replace('_', '-'))
        directory = Path(distribution.locate_file(name))
        if not directory.is_dir():
            raise RuntimeError(f'Missing installed source directory: {name}')
        for source in directory.rglob('*.py'):
            archive.add(source, arcname=str(Path(name) / source.relative_to(directory)))
