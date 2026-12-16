#!/usr/bin/env python3
"""Authoritative local provider source membership, shared by normal and absent builds."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_engine_sources(root=ROOT):
    manifest = json.loads((root / 'Engines/CarWithin/EngineSources.json').read_text())
    if manifest['schemaVersion'] != 1:
        raise ValueError('unsupported provider source manifest')
    source_roots = ('Engines/CarWithin/Source', 'Engines/CarWithin/Adapter')
    if (manifest['sourceRoot'], manifest['adapterRoot']) != source_roots:
        raise ValueError('unexpected engine source roots')
    actual = sorted(p.relative_to(root).as_posix() for folder in source_roots
                    for p in (root / folder).rglob('*.swift') if p.is_file())
    if manifest['sources'] != actual or not actual:
        raise ValueError('engine source manifest does not exactly cover source and adapter Swift files')
    if any((root / p).is_symlink() or not (root / p).resolve().is_relative_to(root.resolve()) for p in actual):
        raise ValueError('invalid engine source path')
    names = [Path(p).name for p in actual]
    # Xcode EXCLUDED_SOURCE_FILE_NAMES uses basenames; no retained source may
    # share a basename with an excluded engine file.
    retained = [*root.glob('App/*.swift'), *(root / 'App/DerPlay').rglob('*.swift'),
                *(root / 'Sources/TDSCarKitCore').rglob('*.swift')]
    if len(names) != len(set(names)) or set(names) & {p.name for p in retained}:
        raise ValueError('engine exclusion basename collision')
    return manifest


def local_source_lock(root=ROOT):
    manifest = load_engine_sources(root)
    hashes = {path: hashlib.sha256((root / path).read_bytes()).hexdigest()
              for path in manifest['sources']}
    return {'schemaVersion': 1,
            'scope': 'Local CarWithin source and adapter bytes only; not an upstream release or complete binary dependency lock.',
            'manifestSHA256': hashlib.sha256((root / 'Engines/CarWithin/EngineSources.json').read_bytes()).hexdigest(),
            'sourceSHA256': hashes,
            'sourceUnitSHA256': hashlib.sha256(json.dumps(hashes, sort_keys=True, separators=(',', ':')).encode()).hexdigest()}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--excluded-names', action='store_true')
    mode.add_argument('--implementation-files', action='store_true')
    mode.add_argument('--record-lock', action='store_true')
    mode.add_argument('--verify-lock', action='store_true')
    args = parser.parse_args()
    m = load_engine_sources()
    if args.record_lock or args.verify_lock:
        lock = ROOT / 'Engines/CarWithin/Version.lock.json'
        expected = local_source_lock()
        if args.record_lock:
            lock.write_text(json.dumps(expected, indent=2) + '\n')
        elif json.loads(lock.read_text()) != expected:
            raise SystemExit('local source unit lock mismatch: review provider changes before recording a new lock')
        print('Local source unit SHA256:', expected['sourceUnitSHA256'])
    elif args.excluded_names:
        print(' '.join(Path(p).name for p in m['sources']))
    elif args.implementation_files:
        print('\n'.join(p for p in m['sources'] if p.startswith(m['sourceRoot'] + '/')))
    else:
        print(f"PASS: {len(m['sources'])} engine/adapter files covered by the common source manifest")
