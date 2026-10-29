"""Verify all nested code; optionally require Developer ID/timestamp/runtime/team."""
from pathlib import Path
import json
import re
import subprocess
import sys

app = Path(sys.argv[1]).resolve()
developer_id = '--developer-id' in sys.argv[2:]
records, problems = [], []
team = None
for candidate in [app] + sorted(app.rglob('*')):
    if candidate != app:
        if candidate.is_symlink() or not candidate.is_file():
            continue
        if 'Mach-O' not in subprocess.check_output(['/usr/bin/file', '-b', str(candidate)], text=True):
            continue
    relative = '.' if candidate == app else str(candidate.relative_to(app))
    verified = subprocess.run(['/usr/bin/codesign', '--verify', '--strict', str(candidate)], capture_output=True, text=True)
    if verified.returncode:
        problems.append(relative + ': ' + verified.stderr.strip())
    result = subprocess.run(['/usr/bin/codesign', '-d', '--verbose=4', str(candidate)], capture_output=True, text=True)
    details = result.stdout + result.stderr
    match = re.search(r'^TeamIdentifier=(.+)$', details, re.M)
    identity_team = match.group(1) if match else None
    if candidate == app:
        team = identity_team
    if developer_id:
        if 'Authority=Developer ID Application:' not in details:
            problems.append(relative + ': not signed with Developer ID Application')
        if not identity_team or identity_team == 'not set' or identity_team != team:
            problems.append(relative + ': missing/mismatched Team ID')
        if 'runtime' not in details:
            problems.append(relative + ': missing hardened runtime')
        if not re.search(r'^Timestamp=', details, re.M):
            problems.append(relative + ': missing secure timestamp')
    records.append({'path': relative, 'team': identity_team})
print(json.dumps({'developer_id_required': developer_id, 'code': records, 'problems': problems}, indent=2))
raise SystemExit(bool(problems))
