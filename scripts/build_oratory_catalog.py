#!/usr/bin/env python3
"""Build Headphoner's allowlisted offline catalog from an already checked-out OPRA snapshot."""
import argparse
import collections
import json
import math
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import parse_qsl, unquote, urlsplit

REVISION = '0b88ecd4e2bef7cf69fd5d50f1d06fb586c10865'
EXPECTED = {'reviewed': 780, 'no_link': 127, 'unsupported_filter': 4, 'out_of_range': 1, 'included': 648}
KINDS = {'peak_dip': 'PK', 'low_shelf': 'LS', 'high_shelf': 'HS'}


def natural(value):
    return type(value) in (int, float) and math.isfinite(value)


def source_link(link):
    u = urlsplit(link)
    return (u.scheme == 'https' and u.netloc == 'www.dropbox.com' and not u.fragment
            and re.fullmatch(r'/(s|scl/fi)/[a-z0-9]+/[^/]+\.pdf', unquote(u.path), re.I)
            and all(k in ('dl', 'rlkey') and re.fullmatch(r'[a-zA-Z0-9]+', v) for k, v in parse_qsl(u.query)))


def make_peq(parameters):
    gain, bands = parameters['gain_db'], parameters['bands']
    if not bands or len(bands) > 32 or not natural(gain) or not -40 <= gain <= 12:
        return None
    ret = [f'Preamp: {gain} dB']
    for i, band in enumerate(bands, 1):
        f, g, q = (band[k] for k in ('frequency', 'gain_db', 'q'))
        if not all(map(natural, (f, g, q))) or not (10 <= f <= 20000 and -24 <= g <= 24 and 0.1 <= q <= 20):
            return None
        ret.append(f"Filter {i}: ON {KINDS[band['type']]} Fc {f} Hz Gain {g} dB Q {q}")
    return '\n'.join(ret) + '\n'


def label(s):
    if not isinstance(s, str) or not (0 < len(s) <= 180) or any(ord(c) < 32 for c in s):
        raise ValueError('invalid catalog label')
    return s.strip()


def build(root, output):
    git = lambda *cmd: subprocess.check_output(['git', '-C', str(root), *cmd], text=True).strip()
    if git('rev-parse', 'HEAD') != REVISION or git('status', '--porcelain', '--untracked-files=all'):
        raise SystemExit('Use a clean checkout of the pinned OPRA revision.')
    read = lambda p: json.loads(p.read_text(encoding='utf-8'))
    records = []
    counts = collections.Counter()
    for path in sorted(root.glob('database/vendors/*/products/*/eq/oratory1990_harman_target/info.json')):
        counts['reviewed'] += 1
        vendor, product = path.parents[4], path.parents[2]
        raw = read(path)
        if (raw.get('author'), raw.get('type')) != ('oratory1990', 'parametric_eq'):
            raise ValueError('unexpected source author or profile format')
        link = raw.get('link')
        if not link:
            counts['no_link'] += 1
            continue
        if not source_link(link):
            raise ValueError('unexpected source PDF link')
        if any(band['type'] not in KINDS for band in raw['parameters']['bands']):
            counts['unsupported_filter'] += 1
            continue
        peq = make_peq(raw['parameters'])
        if peq is None:
            counts['out_of_range'] += 1
            continue
        counts['included'] += 1
        records.append({'id': f'{vendor.name}/{product.name}', 'brand': label(read(vendor/'info.json')['name']),
                        'model': label(read(product/'info.json')['name']), 'details': label(raw['details']),
                        'author': raw['author'], 'source': link, 'upstream_path': path.relative_to(root).as_posix(),
                        'peq': peq})
    if dict(counts) != EXPECTED or len({(x['brand'].casefold(), x['model'].casefold()) for x in records}) != len(records):
        raise SystemExit(f'Snapshot provenance did not match the reviewed subset: {counts}')
    records.sort(key=lambda row: (row['brand'].casefold(), row['model'].casefold(), row['id']))
    license_text = (root/'LICENSE.md').read_text(encoding='utf-8').split('```\n', 2)[1]
    if not license_text.startswith('Attribution-ShareAlike 4.0 International\n'):
        raise ValueError('upstream data license text changed')
    output.mkdir(parents=True, exist_ok=True)
    content = {'schema': 1, 'opra_revision': REVISION, 'data_license': 'CC-BY-SA-4.0', 'profiles': records}
    (output/'Oratory1990.json').write_text(json.dumps(content, ensure_ascii=False, separators=(',', ':'))+'\n', encoding='utf-8')
    (output/'CC-BY-SA-4.0.txt').write_text(license_text, encoding='utf-8')
    print(f'{len(records)} profiles; {len({p["brand"] for p in records})} brand labels')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('opra_checkout', type=Path)
    p.add_argument('output', type=Path)
    args = p.parse_args()
    try:
        build(args.opra_checkout.resolve(), args.output.resolve())
    except (ValueError, KeyError, TypeError) as e:
        sys.exit(f'Catalog build refused: {e}')
