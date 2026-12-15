import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[1]
assets = root / 'Resources' / 'Catalog'
manifest = json.loads((assets / 'Oratory1990.json').read_text(encoding='utf-8'))
assert manifest['schema'] == 1 and manifest['data_license'] == 'CC-BY-SA-4.0'
assert manifest['opra_revision'] == '0b88ecd4e2bef7cf69fd5d50f1d06fb586c10865'
assert 'Attribution-ShareAlike 4.0 International' in (assets / 'CC-BY-SA-4.0.txt').read_text(encoding='utf-8')
assert manifest['opra_revision'] in (assets / 'Credits.txt').read_text(encoding='utf-8')
records = manifest['profiles']
keys = set()
for row in records:
    assert row['author'] == 'oratory1990'
    assert re.fullmatch(r'database/vendors/[^/]+/products/[^/]+/eq/oratory1990_harman_target/info.json', row['upstream_path'])
    source = urlsplit(row['source'])
    assert source.scheme == 'https' and source.netloc == 'www.dropbox.com' and source.path.lower().endswith('.pdf')
    assert row['brand'] and row['model'] and row['details'] and row['id'] not in keys
    assert '\0' not in row['peq'] and len(row['peq'].encode()) <= 131072
    keys.add(row['id'])
assert len(keys) == 648
subprocess.run([sys.argv[1]], input=''.join(row['peq'] + '\x00' for row in records).encode(), check=True)
