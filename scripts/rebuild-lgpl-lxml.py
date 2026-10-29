"""Rebuild the shipped lxml/libiconv versions in a fresh directory, offline.

Optional argument: a modified libiconv source directory. Neither that directory
nor the prepared application/runtime is modified. Requires the prepared CPython
and setuptools, or equivalent CPython 3.12 build tools in a source-release layout.
"""
import hashlib
import os
from pathlib import Path
import shutil
import runpy
import sys
import tarfile
import tempfile

project = Path(__file__).resolve().parents[1]
modified_input = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
sources = Path(os.environ.get('BOOKVOICED_DEPENDENCY_SOURCES', project / 'Distribution/Notices/Sources')).resolve()
resume = os.environ.get('BOOKVOICED_LGPL_WORK')
work = Path(resume).resolve() if resume else Path(tempfile.mkdtemp(prefix='lgpl-lxml-', dir=project / 'build'))
if not (work / 'lxml-6.1.3/setup.py').exists():
    with tarfile.open(sources / 'pypi-lxml-6.1.3.tar.gz') as t:
        t.extractall(work, filter='data')
root = work / 'lxml-6.1.3'
cache = root / 'libs'
cache.mkdir(exist_ok=True)
for name in ('libiconv-1.18.tar.gz', 'libxml2-2.14.6.tar.xz', 'libxslt-1.1.43.tar.xz', 'zlib-1.3.2.tar.gz'):
    shutil.copyfile(sources / name, cache / name)
os.environ['MACOSX_DEPLOYMENT_TARGET'] = '15.6'
os.environ['ARCHFLAGS'] = '-arch arm64'
os.chdir(root)
sys.path.insert(0, str(root))
import buildlibxml

# Upstream probes remote version directories even with a pinned local archive.
# Bypass only that lookup and retain its published archive-digest verification.
for function, filename in (
    ('download_zlib', 'zlib-1.3.2.tar.gz'),
    ('download_libiconv', 'libiconv-1.18.tar.gz'),
    ('download_libxml2', 'libxml2-2.14.6.tar.xz'),
    ('download_libxslt', 'libxslt-1.1.43.tar.xz'),
):
    archive = cache / filename
    expected = buildlibxml.ARCHIVE_HASHES[filename]
    algorithm, digest = expected.split(':', 1) if ':' in expected else ('sha256', expected)
    if hashlib.new(algorithm, archive.read_bytes()).hexdigest() != digest:
        raise SystemExit('Source digest mismatch: ' + filename)
    setattr(buildlibxml, function, lambda *args, path=str(archive): path)
paths = list(buildlibxml.download_libs(str(cache), 'build/tmp',
                                     '2.14.6', '1.1.43', '1.18', '1.3.2'))
if modified_input:
    modified = modified_input
    if not (modified / 'configure').is_file():
        raise SystemExit('Modified libiconv directory must contain configure')
    paths[1] = str(work / 'modified-libiconv')
    shutil.copytree(modified, paths[1])
# Run upstream's complete static-deps setup in this process, with the validated
# local source directories substituted for the network/extraction step.
buildlibxml.download_libs = lambda *args, **kwargs: paths
sys.argv = ['setup.py', 'bdist_wheel', '--without-cython', '--static-deps',
            '--libxml2-version=2.14.6', '--libxslt-version=1.1.43',
            '--libiconv-version=1.18', '--zlib-version=1.3.2', '--multicore=4']
runpy.run_path(str(root / 'setup.py'), run_name='__main__')
print('Rebuilt wheel (prepared runtime unchanged):', root / 'dist')
