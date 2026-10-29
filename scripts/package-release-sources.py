"""Make version-matched source snapshots using a narrow source allowlist."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile

project = Path(__file__).resolve().parents[1]
destination = Path(sys.argv[1]).resolve()
backend = Path(os.environ.get('BOOKVOICED_BACKEND_ROOT', project / '../../epub-to-m4b')).resolve()
destination.mkdir(parents=True, exist_ok=True)


def safe(path):
    return (path.is_file() and not path.is_symlink()
            and not any(p.startswith('.') or p in {'__pycache__', 'xcuserdata'} for p in path.parts)
            and path.suffix not in {'.pyc', '.p12', '.p8', '.key', '.pem', '.log'})


def write_archive(name, entries):
    target = destination / name
    if target.exists():
        raise SystemExit(f'Refusing to overwrite source snapshot: {target}')
    manifest = []
    with tarfile.open(target, 'w:gz') as t:
        for path, relative in sorted(entries, key=lambda e: e[1]):
            if not safe(path):
                continue
            t.add(path, arcname=relative, recursive=False)
            manifest.append({'path': relative, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
    return {'file': name, 'sha256': hashlib.sha256(target.read_bytes()).hexdigest(), 'files': manifest}


app_sources = []
for folder in ('BookVoiced', 'BookVoicedTests'):
    app_sources.extend((p, 'BookVoiced/' + str(p.relative_to(project))) for p in (project / folder).rglob('*'))
for p in (project / 'BookVoiced.xcodeproj').rglob('*'):
    if p.name in {'project.pbxproj', 'contents.xcworkspacedata'} or p.suffix == '.xcscheme':
        app_sources.append((p, 'BookVoiced/' + str(p.relative_to(project))))
for p in (project / 'scripts').iterdir():
    if p.suffix in {'.py', '.sh', '.swift', '.spec'}:
        app_sources.append((p, 'BookVoiced/scripts/' + p.name))
for p in (project / 'Distribution').iterdir():
    if p.suffix in {'.md', '.txt', '.lock'} and 'approval' not in p.name:
        app_sources.append((p, 'BookVoiced/Distribution/' + p.name))
for name in ('README.md', 'PRODUCT.md', 'LICENSE', 'LICENSE.txt', 'LICENSE.md'):
    p = project / name
    if p.is_file():
        app_sources.append((p, 'BookVoiced/' + name))
for p in (project / 'Verification').rglob('*'):
    if p.suffix in {'.swift', '.sh'}:
        app_sources.append((p, 'BookVoiced/' + str(p.relative_to(project))))

converter_sources = [(p, 'epub-to-m4b/src/' + str(p.relative_to(backend / 'src')))
                     for p in (backend / 'src').rglob('*.py')]
for name in ('pyproject.toml', 'README.md', 'LICENSE', 'LICENSE.txt', 'LICENSE.md', 'BOOKVOICED-LICENSE.md'):
    p = backend / name
    if p.is_file():
        converter_sources.append((p, 'epub-to-m4b/' + name))
if not (backend / 'LICENSE').is_file():
    raise SystemExit('The licensed external converter must include its LICENSE file.')
converter_sources.append((backend / 'models/verified-models.json', 'epub-to-m4b/models/verified-models.json'))
if not converter_sources:
    raise SystemExit('External converter source missing')

dependencies = [(p, 'Dependencies/' + str(p.relative_to(project / 'Distribution/Notices')))
                for p in (project / 'Distribution/Notices').rglob('*')]
sources = [write_archive('BookVoiced-source.tar.gz', app_sources),
           write_archive('BookVoiced-converter-source.tar.gz', converter_sources),
           write_archive('BookVoiced-dependency-sources.tar.gz', dependencies)]
head = subprocess.check_output(['git', '-C', str(project), 'rev-parse', 'HEAD'], text=True).strip()
(destination / 'SOURCE-MANIFEST.json').write_text(json.dumps({
    'base_app_commit': head, 'working_tree_snapshot': True,
    'original_code_licence': 'AGPL-3.0-or-later for original app, converter and integration code',
    'archives': sources,
}, indent=2) + '\n')
print('Prepared separate app, external converter and dependency source archives.')
