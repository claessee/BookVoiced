"""Fail if the preserved engine differs from the source being prepared for it."""
import hashlib
import json
import marshal
import os
from pathlib import Path
import sys
from PyInstaller.archive.readers import CArchiveReader, ZlibArchiveReader

project = Path(__file__).resolve().parents[1]
backend = Path(os.environ.get('BOOKVOICED_BACKEND_ROOT', project / '../../epub-to-m4b')).resolve()
engine = project / 'build/engine-dist/BookVoicedEngine.app/Contents/MacOS/bookvoiced-engine'
# Read the PYZ from the actual shipped executable, not a possibly stale work cache.
archive = CArchiveReader(str(engine))
pyz_name = next(name for name in archive.toc if name.endswith('.pyz'))
pyz = archive.open_embedded_archive(pyz_name)
records = []
for name in pyz.toc:
    if name.startswith('epub_to_m4b'):
        relative = Path(*name.split('.'))
        source = backend / 'src' / relative.with_suffix('.py')
        if not source.exists():
            source = backend / 'src' / relative / '__init__.py'
        label = 'converter/src/' + str(source.relative_to(backend / 'src'))
    elif name == 'sandbox_espeak':
        source = project / 'scripts/sandbox_espeak.py'
        label = 'BookVoiced/scripts/sandbox_espeak.py'
    else:
        continue
    frozen = pyz.extract(name)
    current = compile(source.read_bytes(), frozen.co_filename, 'exec', dont_inherit=True)
    if frozen != current:
        raise SystemExit(f'Prepared engine/source mismatch: {label}. Rebuild the engine before release.')
    records.append({'path': label, 'sha256': hashlib.sha256(source.read_bytes()).hexdigest()})
frozen = marshal.loads(archive.extract('engine-entry'))
source = project / 'scripts/engine-entry.py'
if frozen != compile(source.read_bytes(), frozen.co_filename, 'exec', dont_inherit=True):
    raise SystemExit('Frozen engine-entry differs from source; rebuild the engine.')
records.append({'path': 'BookVoiced/scripts/engine-entry.py', 'sha256': hashlib.sha256(source.read_bytes()).hexdigest()})
if len(records) < 3:
    raise SystemExit('No converter code found in frozen engine')
print(json.dumps({'verified_frozen_sources': records}, indent=2))
