#!/usr/bin/env python3
"""Require terminal evidence for each gate, not merely a green parent step."""
import argparse
import csv
import json
from pathlib import Path

MANIFEST = json.loads(Path(__file__).with_name('ci256_gate_manifest.json').read_text())


def verify(root, profile, carlink, portable=False):
    root = Path(root)
    required = list(MANIFEST['portable']) if portable else [
        *MANIFEST['mac_preflight'], *MANIFEST['build'], *MANIFEST['media'], *MANIFEST['independent']]
    if not portable and carlink:
        required += MANIFEST['rust']
        if profile == 'full':
            required += MANIFEST['rust_full']
    results, errors = {}, []
    for gate in required:
        try:
            path = root / (gate + '.log.status.json')
            record = json.loads(path.read_text())
            if record['stage'] != gate or record['event'] != 'end' or type(record['exit_code']) is not int:
                raise ValueError('missing terminal stage identity')
            results[gate] = record['exit_code']
            if record['exit_code'] != 0:
                errors.append(f'{gate}: exit {record["exit_code"]}')
        except (OSError, ValueError, KeyError, TypeError) as e:
            errors.append(f'{gate}: missing/invalid evidence ({e})')
    if not portable and profile == 'full':
        for shard in range(1, 5):
            expected = list(MANIFEST['f04'])[shard-1::4]
            try:
                with (root / 'f04' / str(shard) / 'results.tsv').open(newline='') as f:
                    rows = list(csv.DictReader(f, delimiter='\t'))
                if [r['gate'] for r in rows] != expected:
                    raise ValueError('wrong gate membership/order (missing or duplicate)')
                for row in rows:
                    gate = row['gate']
                    rc = int(row['exit_code'])
                    evidence = json.loads((root / 'f04' / str(shard) / (gate + '.log.status.json')).read_text())
                    if evidence['stage'] != gate or evidence['event'] != 'end' or evidence['exit_code'] != rc:
                        raise ValueError(f'{gate}: terminal evidence mismatch')
                    results['f04/' + gate] = rc
                    if rc != 0:
                        errors.append(f'F04 {gate}: exit {rc}')
            except (OSError, ValueError, KeyError, TypeError) as e:
                errors.append(f'F04 shard {shard}: {e}')
    return {'profile': profile, 'carlink': carlink, 'portable': portable, 'results': results, 'errors': errors}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root', type=Path, required=True)
    p.add_argument('--profile', choices=['quick', 'full'], required=True)
    p.add_argument('--carlink', choices=['true', 'false'], required=True)
    p.add_argument('--portable', action='store_true')
    a = p.parse_args()
    result = verify(a.root, a.profile, a.carlink == 'true', a.portable)
    text = json.dumps(result, ensure_ascii=False, indent=2)
    (a.root / 'gate-results.json').write_text(text + '\n', encoding='utf-8')
    print(text)
    return int(bool(result['errors']))


if __name__ == '__main__':
    raise SystemExit(main())
