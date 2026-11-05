"""Fail packaging if the app or any bundled executable loses its sandbox."""
import json
import plistlib
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1]).resolve()
development = '--development' in sys.argv[2:]
expected_app = {
    'com.apple.security.app-sandbox': True,
    'com.apple.security.network.client': True,
    'com.apple.security.files.user-selected.read-write': True,
    'com.apple.security.files.bookmarks.app-scope': True,
}
expected_helper = {
    'com.apple.security.app-sandbox': True,
    'com.apple.security.inherit': True,
}
required = ['Contents/MacOS/BookVoiced',
            'Contents/Helpers/BookVoicedEngine.app/Contents/MacOS/bookvoiced-engine',
            'Contents/MacOS/Tools/ffmpeg', 'Contents/MacOS/Tools/ffprobe']
problems, records = [], []
for relative in required:
    if not (app / relative).is_file():
        problems.append(f'Missing executable: {relative}')
for candidate in app.rglob('*'):
    if not candidate.is_file() or candidate.is_symlink():
        continue
    description = subprocess.check_output(['/usr/bin/file', '-b', str(candidate)], text=True)
    if 'Mach-O' not in description or 'executable' not in description:
        continue
    relative = str(candidate.relative_to(app))
    result = subprocess.run(['/usr/bin/codesign', '-d', '--entitlements', ':-', str(candidate)],
                            capture_output=True)
    try:
        entitlements = plistlib.loads(result.stdout)
    except Exception:
        entitlements = {}
    sandbox = {k: v for k, v in entitlements.items() if k.startswith('com.apple.security.')}
    if development and sandbox.get('com.apple.security.get-task-allow') is True:
        sandbox.pop('com.apple.security.get-task-allow')
    expected = expected_app if relative == required[0] else expected_helper
    if sandbox != expected:
        problems.append(f'{relative}: unexpected sandbox entitlements {sandbox}')
    records.append({'path': relative, 'entitlements': entitlements})
verification = subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)],
                              capture_output=True, text=True)
if verification.returncode:
    problems.append(verification.stderr.strip())
print(json.dumps({'app': str(app), 'development_signature': development, 'executables': records, 'problems': problems}, indent=2))
raise SystemExit(bool(problems))
