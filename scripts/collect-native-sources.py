"""Collect the prepared runtime's native inputs; never install or execute them."""
import hashlib
import json
from pathlib import Path
import tarfile
import urllib.request

project = Path(__file__).resolve().parents[1]
output = project / 'Distribution/Notices/Sources'
report = output / 'NATIVE-SOURCES.json'
old = json.loads(report.read_text()) if report.exists() else {'sources': []}
cached = {r['file']: r for r in old['sources']}
records = []


def member(archive, suffix):
    with tarfile.open(output / archive) as t:
        item = next(m for m in t.getmembers() if m.name.split('/', 1)[-1] == suffix)
        return t.extractfile(item).read()


def fetch(url, filename, expected, algorithm='sha256'):
    destination = output / filename
    previous = cached.get(filename)
    if destination.exists():
        data = destination.read_bytes()
    else:
        request = urllib.request.Request(url, headers={'User-Agent': 'BookVoiced-source-preparation'})
        with urllib.request.urlopen(request, timeout=60) as r:
            data = r.read()
    if hashlib.new(algorithm, data).hexdigest() != expected:
        raise RuntimeError(f'Native source digest mismatch: {filename}')
    digest = hashlib.sha256(data).hexdigest()
    if previous and previous['sha256'] != digest:
        raise RuntimeError(f'Native cached digest changed: {filename}')
    if not destination.exists():
        temporary = destination.with_suffix(destination.suffix + '.partial')
        temporary.write_bytes(data)
        temporary.replace(destination)
    records.append({'file': filename, 'url': url, 'sha256': digest,
                    'upstream_digest': f'{algorithm}:{expected}'})
    report.write_text(json.dumps({'sources': records}, indent=2) + '\n')
    print(filename, flush=True)


# The full-runtime metadata was already matched to the installed libpython.
downloads = json.loads(member('python-build-standalone-20260929.tar.gz', 'pythonbuild/downloads.json'))
metadata = json.loads((output.parent / 'Python/PYTHON.json').read_text())
engine = project / 'build/engine-dist/BookVoicedEngine.app'
frozen_names = {p.name for p in engine.rglob('*') if p.is_file()}
links = set()
extensions = []
for name, variants in metadata['build_info']['extensions'].items():
    for variant in variants:
        shared = variant.get('shared_lib')
        if shared and Path(shared).name not in frozen_names:
            continue
        extensions.append(name)
        links.update(r['name'] for r in variant.get('links', []) if 'path_static' in r)
for component, info in downloads.items():
    if not (links & set(info.get('library_names', []))):
        continue
    if component.startswith('openssl') and component != 'openssl-3.5':
        continue
    fetch(info['url'], 'python-' + info['url'].rsplit('/', 1)[-1], info['sha256'])

report.write_text(json.dumps({
    'sources': records,
    'python_static_libraries': sorted(links),
    'python_extensions_in_frozen_libpython_or_bundle': sorted(set(extensions)),
    'scope': 'Pinned upstream build inputs; no claim of byte-identical wheel reproduction.',
}, indent=2) + '\n')
