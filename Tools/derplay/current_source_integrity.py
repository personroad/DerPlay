"""Current source inventory, independent of historical recovery chains."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DIRECTORIES = ('App', 'Sources', 'ThirdParty', 'Tests', 'TDSCarKit.xcodeproj', 'Tools', '.github/workflows')
FILES = ('Package.swift', 'docs/localization/en/Localizable.xcstrings')


def inventory(root):
    paths = [root / name for name in FILES]
    for name in DIRECTORIES:
        directory = root / name
        if not directory.is_dir() or directory.is_symlink():
            raise ValueError('Missing or linked directory: ' + name)
        paths.extend(p for p in directory.rglob('*') if p.is_file() or p.is_symlink())
    result = {}
    for p in sorted(paths):
        if '__pycache__' in p.parts or p.suffix == '.pyc':
            continue
        if p.is_symlink() or not p.is_file() or any(a.is_symlink() for a in p.parents if a != root and root in a.parents):
            raise ValueError('Missing or linked source: ' + str(p))
        result[p.relative_to(root).as_posix()] = hashlib.sha256(p.read_bytes()).hexdigest()
    return result


def verify(root, expected):
    actual = inventory(root)
    return sorted(n for n in actual.keys() | expected.keys() if actual.get(n) != expected.get(n))


def verify_bytes(root, name, raw):
    """Validate supplied bytes against the current manifest; never reconstruct history."""
    root = Path(root)
    manifest_path = root / 'DerPlay/R337-current-source.json'
    expected = json.loads(manifest_path.read_text())
    actual = hashlib.sha256(raw).hexdigest()
    if name not in expected or expected[name] != actual:
        raise AssertionError('Current source digest mismatch: ' + name)
    return raw


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['record', 'verify'])
    parser.add_argument('manifest', type=Path)
    args = parser.parse_args()
    if args.action == 'record':
        args.manifest.write_text(json.dumps(inventory(ROOT), indent=2, sort_keys=True) + '\n')
    else:
        differences = verify(ROOT, json.loads(args.manifest.read_text()))
        if differences:
            print('\n'.join(differences))
            return 1
        print('Current source inventory verified')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
