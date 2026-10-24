"""Reject nonportable load paths, wrong architecture, or a post-15.6 deployment target."""
import json
import re
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1]).resolve()
records = []
problems = []
seen = set()
for candidate in app.rglob('*'):
    if not candidate.is_file() or candidate.is_symlink():
        continue
    if candidate.resolve() in seen:
        continue
    description = subprocess.check_output(['/usr/bin/file', '-b', str(candidate)], text=True)
    if 'Mach-O' not in description:
        continue
    seen.add(candidate.resolve())
    if 'arm64' not in description:
        problems.append(f'{candidate}: no Apple Silicon slice')
    version = subprocess.check_output(['/usr/bin/otool', '-l', str(candidate)], text=True)
    minimums = re.findall(r'\b(?:minos|version) (\d+\.\d+(?:\.\d+)?)', version)
    # Only deployment commands; other load commands also contain version numbers.
    minimums = re.findall(r'cmd LC_(?:BUILD_VERSION|VERSION_MIN_MACOSX).*?\n\s+(?:minos|version) (\d+\.\d+(?:\.\d+)?)', version, re.S)
    for minimum in minimums:
        if tuple(map(int, minimum.split('.')[:2])) > (15, 6):
            problems.append(f'{candidate}: requires macOS {minimum}')
    loads = subprocess.check_output(['/usr/bin/otool', '-L', str(candidate)], text=True)
    for line in loads.splitlines()[1:]:
        dependency = line.strip().split(' (', 1)[0]
        if dependency.startswith('/') and not dependency.startswith(('/usr/lib/', '/System/Library/')):
            problems.append(f'{candidate}: external dependency {dependency}')
    for rpath in re.findall(r'cmd LC_RPATH\s+cmdsize \d+\s+path (.+?) \(offset', version):
        if rpath.startswith('/') and not rpath.startswith(('/usr/lib/', '/System/Library/')):
            problems.append(f'{candidate}: external rpath {rpath}')
    records.append({'path': str(candidate.relative_to(app)), 'minimum_macos': minimums})
if not records:
    problems.append('No Mach-O binaries found')
print(json.dumps({'app': str(app), 'binaries': records, 'problems': problems}, indent=2))
raise SystemExit(bool(problems))
