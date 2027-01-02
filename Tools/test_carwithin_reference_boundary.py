#!/usr/bin/env python3
"""Independent reference audit, not a replacement for historical provenance.
Offline mode guards the reviewed DerPlay bytes; --archive verifies the actual
new upstream bytes as well. Neither mode claims Apple/device acceptance.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
import shutil
import zipfile
from upstream_provenance import archive_files, safe_rel

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = 'Upstream/CarWithin-ca5f872-reference.json'
BOUNDARY = 'Upstream/CarWithin-ca5f872-boundary.json'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def protected_path(p):
    # Only dedicated production source/resources, not shared UI or test files.
    # New dedicated files also require a deliberate review of this inventory.
    if p.startswith('App/Protocols/CarLink/'):
        return True
    if p.startswith(('Modules/DerPlayNinebotProtocol/', 'Modules/DerPlayBMSCredentials/')):
        return '/Tests/' not in p
    if p.startswith(('App/', 'Sources/')):
        return bool(re.search(r'ninebot|bms|carlink', Path(p).name, re.I)) and p.endswith(('.swift', '.c', '.h', '.rs', '.xcconfig'))
    return False


def tracked_scope(root):
    raw = subprocess.check_output(['git', '-C', str(root), 'ls-files', '-z', '--cached', '--others', '--exclude-standard'])
    return {p for p in raw.decode('utf-8').split('\0') if p and protected_path(p)}


def verify_protected(root, pins):
    actual = tracked_scope(root)
    require(actual == set(pins), f'protected file inventory changed: added={sorted(actual-set(pins))}, removed={sorted(set(pins)-actual)}')
    for p, expected in pins.items():
        f = root / safe_rel(p)
        require(f.is_file() and not f.is_symlink(), f'protected file missing or symlink: {p}')
        require(sha(f.read_bytes()) == expected, f'protected file changed; independent review required: {p}')


def normalize_wire(data):
    text = re.sub(r'^(\s*)public ', r'\1', data.decode(), flags=re.M).replace('    init() {}\n', '')
    text = re.sub(r'Bundle\.main\.localizedString\(forKey: ("[^"\n]+"), value: \1, table: nil\)', r'CWL(\1)', text)
    for payload in ('annexB', 'jpeg'):
        fixed = f'{payload}.subdata(in: ({payload}.startIndex + offset)..<({payload}.startIndex + offset + count))'
        require(text.count(fixed) == 1, f'missing reviewed slice repair: {payload}')
        text = text.replace(fixed, f'{payload}.subdata(in: offset..<(offset + count))')
    return text.replace('// 而原样发出，车机解出损坏的 P 帧，表现为重影、拖影和卡顿。', '// 而原样发出，仪表解出损坏的 P 帧，表现为重影、拖影和卡顿。').encode()


def normalize_credentials(data):
    text = re.sub(r'^(\s*)public ', r'\1', data.decode(), flags=re.M)
    return text.replace('''    struct Access: Codable {
        var password: String; public var mac: String
        init(password: String, mac: String) { self.password = password; self.mac = mac }
    }''', '''    struct Access: Codable { var password: String; var mac: String }''').encode()


def verify_reference(root, manifest, review, archive=None):
    files = manifest['files']
    if archive is not None:
        require(sha(archive.read_bytes()) == manifest['archiveSHA256'], 'reference archive SHA256 mismatch')
        with zipfile.ZipFile(archive) as z:
            require(z.comment.decode() == manifest['archiveCommitComment'], 'reference archive comment mismatch')
            require(z.testzip() is None, 'reference archive CRC failure')
        data = archive_files(archive)
        require(set(data) == set(files), 'upstream inventory mismatch')
        for p, info in files.items():
            require(len(data[p]) == info['bytes'] and sha(data[p]) == info['sha256'], f'upstream file mismatch: {p}')
        print(f'PASS: actual upstream archive CRC, SHA256 and {len(files)} files verified')
    else:
        print('NOT CHECKED: upstream archive not supplied; using recorded reference hashes only')
    for row in review['comparison']:
        source = row['upstream']
        require(source in files, f'unknown upstream comparison file: {source}')
        if row['destination'] is None:
            require(row['status'] == 'unmapped', f'bad unmapped record: {source}')
            continue
        target = root / safe_rel(row['destination'])
        require(target.is_file(), f'missing comparison target: {target}')
        if row['status'] == 'normalized':
            normalized = (normalize_wire if source.endswith('/NinebotProtocol.swift') else normalize_credentials)(target.read_bytes())
            require(sha(normalized) == files[source]['sha256'], f'normalized reference mismatch: {source}')
        elif row['status'] == 'identical':
            require(sha(target.read_bytes()) == files[source]['sha256'], f'identical reference mismatch: {source}')
        elif row['status'] == 'different':
            require(sha(target.read_bytes()) == row['destinationSHA256'], f'comparison changed; review required: {source}')
        else:
            raise ValueError(f'unknown comparison status: {row["status"]}')
    print('PASS: recorded reference routes, exact matches and explicitly normalized wire/credential seams')



def self_test(root, manifest, review):
    """Exercise failure paths in a temporary repo; never edit active source."""
    def rejected(action, expected):
        try:
            action()
        except ValueError as error:
            require(expected in str(error), f'unexpected rejection: {error}')
        else:
            raise ValueError(f'negative test accepted: {expected}')

    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        clone = tmp / 'fixture'
        subprocess.run(['git', 'init', '-q', str(clone)], check=True)
        pins = review['protectedFiles']
        for p in pins:
            dst = clone / p
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(root / p, dst)
        subprocess.run(['git', '-C', str(clone), 'add', '-f', '.'], check=True)
        verify_protected(clone, pins)
        victim = clone / 'App/NinebotOutput.swift'
        before = victim.read_bytes()
        victim.write_bytes(before + b'\n// mutation\n')
        rejected(lambda: verify_protected(clone, pins), 'protected file changed')
        victim.write_bytes(before)
        extra = clone / 'App/NinebotNew.swift'
        extra.write_text('// fixture')
        rejected(lambda: verify_protected(clone, pins), 'protected file inventory changed')
        extra.unlink()
        victim.unlink()
        rejected(lambda: verify_protected(clone, pins), 'protected file missing')
        wrong = tmp / 'wrong.zip'
        wrong.write_bytes(b'invalid archive')
        rejected(lambda: verify_reference(root, manifest, review, wrong), 'reference archive SHA256 mismatch')
    print('PASS: mutation, addition, deletion and wrong archive rejected in isolated fixture')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--archive', type=Path, help='original CarWithin-main.zip; omit for offline hash guard only')
    ap.add_argument('--self-test', action='store_true', help='exercise guard failure cases in a temporary repo')
    args = ap.parse_args()
    manifest = json.loads((ROOT / MANIFEST).read_text())
    review = json.loads((ROOT / BOUNDARY).read_text())
    verify_protected(ROOT, review['protectedFiles'])
    print(f'PASS: {len(review["protectedFiles"])} dedicated DerPlay files unchanged from reviewed candidate')
    verify_reference(ROOT, manifest, review, args.archive)
    if args.self_test:
        self_test(ROOT, manifest, review)
    print('HISTORICAL ARCHIVE: unavailable, not verified; original audit retained unchanged')
    print('LIMIT: source/hash guard only; use independent wire, BMS and bridge behavior tests plus Apple/device acceptance')


if __name__ == '__main__':
    main()
