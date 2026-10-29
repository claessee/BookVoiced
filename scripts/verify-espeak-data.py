"""Compare wheel data with the pinned eSpeak source's compiled data.

Upstream sorts equal-name rule groups by allocation address. Compare rule/phoneme
records too, rather than mistaking a reordered group for missing source. This is
source-provenance evidence, not a claim of behavioral equivalence for other voices.
"""
from collections import Counter
import hashlib
import json
from pathlib import Path
import struct

project = Path(__file__).resolve().parents[1]
installed = project / 'build/portable/python/lib/python3.12/site-packages/espeakng_loader/espeak-ng-data'
rebuilt = project / 'build/portable/espeak-build/espeak-ng-data'


def dictionary_records(data):
    offset = struct.unpack('<II', data[:8])[1]
    position, group, common = offset, b'', b''
    records = []
    while position < len(data):
        if data[position] in (0, 7):  # end marker or RULE_GROUP_END
            position += 1
            continue
        if data[position] == 6:  # RULE_GROUP_START
            end = data.index(0, position + 1)
            group = data[position + 1:end]
            common = b''
            position = end + 1
            continue
        end = data.index(0, position)
        chunk, position = data[position:end], end + 1
        save_common = chunk.startswith(b'\x04')
        chunk = chunk[1:] if save_common else chunk
        rule, separator, phonemes = chunk.partition(b'\x03')
        if separator:
            if save_common:
                common = phonemes
        else:
            phonemes = common
        records.append((group, rule, phonemes))
    return data[:offset], Counter(records)


records, problems = [], []
for path in sorted(installed.rglob('*')):
    if not path.is_file():
        continue
    relative = path.relative_to(installed)
    target = rebuilt / relative
    content = path.read_bytes()
    result = 'byte-identical'
    if not target.is_file():
        problems.append(str(relative) + ': missing rebuilt data')
        continue
    other = target.read_bytes()
    if content != other:
        if path.name.endswith('_dict') and dictionary_records(content) == dictionary_records(other):
            result = 'same dictionary section and rule/phoneme records; group ordering differs'
        else:
            problems.append(str(relative) + ': source/data mismatch')
    records.append({'path': str(relative), 'sha256': hashlib.sha256(content).hexdigest(), 'comparison': result})
print(json.dumps({'source_commit': '4870adfa25b1a32b4361592f1be8a40337c58d6c',
                  'data_files': records, 'problems': problems}, indent=2))
raise SystemExit(bool(problems))
