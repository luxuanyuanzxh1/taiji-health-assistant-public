"""Read the real Swift formatter output with Python's standard CSV/JSON libraries."""
import csv
import json
import sys
from pathlib import Path
base = Path(sys.argv[1])
expected = json.loads((base / 'fixture.json').read_text())
rows = list(csv.DictReader((base / 'fixture.csv').open(newline='')))
root = None
for row in rows:
    value = json.loads(row['value_json'])
    assert row['type'] in ('object', 'array', 'null', 'number', 'boolean', 'string')
    if row['type'] == 'string':
        assert not row['value_json'].lstrip().startswith(('=', '+', '-', '@', '\t', '\r'))
    if not row['path']:
        root = value
        continue
    parts = [p.replace('~1', '/').replace('~0', '~') for p in row['path'][1:].split('/')]
    target = root
    for part in parts[:-1]:
        target = target[int(part)] if isinstance(target, list) else target[part]
    if isinstance(target, list):
        assert int(parts[-1]) == len(target)
        target.append(value)
    else:
        target[parts[-1]] = value
assert root == expected
print(f'PASS standard CSV lossless JSON reconstruction: {len(rows)} typed rows')
