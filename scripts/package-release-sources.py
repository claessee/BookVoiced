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
backend = Path(os.environ.get('BOOKVOICED_BACKEND_ROOT', project / 'Engine')).resolve()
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

# The narration engine is part of the app source; model weights are excluded
# (verified-models.json records their download URLs, sizes and SHA-256).
engine_sources = [
    (p, 'BookVoiced/Engine/src/' + str(p.relative_to(backend / 'src')))
    for p in (backend / 'src').rglob('*')
    if p.is_file() and (
        p.suffix == '.py'
        or any(token in p.name.upper() for token in ('LICENSE', 'LICENCE', 'COPYING', 'NOTICE'))
    )
]
if not engine_sources:
    raise SystemExit('Engine source missing')
engine_sources += [(p, 'BookVoiced/Engine/tests/' + p.name) for p in (backend / 'tests').glob('*.py')]
for name in ('pyproject.toml', 'requirements.lock', 'README.md', 'models/verified-models.json'):
    if (backend / name).is_file():
        engine_sources.append((backend / name, 'BookVoiced/Engine/' + name))
app_sources += engine_sources

dependencies = [(p, 'Dependencies/' + str(p.relative_to(project / 'Distribution/Notices')))
                for p in (project / 'Distribution/Notices').rglob('*')]
sources = [write_archive('BookVoiced-source.tar.gz', app_sources),
           write_archive('BookVoiced-dependency-sources.tar.gz', dependencies)]
head = subprocess.check_output(['git', '-C', str(project), 'rev-parse', 'HEAD'], text=True).strip()
(destination / 'SOURCE-MANIFEST.json').write_text(json.dumps({
    'base_app_commit': head, 'working_tree_snapshot': True,
    'original_code_licence': 'AGPL-3.0-or-later for original app, engine and integration code',
    'archives': sources,
}, indent=2) + '\n')
print('Prepared app (including engine) and dependency source archives.')
