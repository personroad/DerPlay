#!/usr/bin/env python3
"""Bind a separately built iPhoneOS framework pair to its exact source and toolchain.

This is a local integrity/admission gate, not a signature, ABI certification or
runtime test. The consumer still has to compile and inspect real Apple binaries.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path

from carwithin_source_unit import ROOT, local_source_lock
from native_link_membership import SHARED_SWIFT

FRAMEWORKS = ('DerPlayNativeBoundary', 'CarWithinNativeUnit')
LOCK = 'Engines/CarWithin/Version.lock.json'
REVISION = 'Engines/CarWithin/Revision.json'
SOURCE_MANIFEST = 'Engines/CarWithin/EngineSources.json'
MANIFEST = 'provider-artifact.json'
SHARED_FIXED = (*SHARED_SWIFT, 'Native/CarWithinSharedImports.swift',
                'Native/FrameworkHeaders/DerPlayNativeBoundary.h',
                'Native/CarWithinSharedCrypto/module.modulemap',
                'Modules/DerPlayIntegrationContracts/Package.swift',
                'Tools/native_link_membership.py')
SHARED_TREES = ('Sources/CTDSCarKitCrypto', 'Modules/DerPlayIntegrationContracts/Sources')


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def git(root: Path, *args: str) -> bytes:
    return subprocess.check_output(['git', *args], cwd=root, stderr=subprocess.PIPE)


def json_at(root: Path, commit: str, path: str) -> dict:
    return json.loads(git(root, 'show', f'{commit}:{path}'))


def clean_head(root: Path) -> str:
    if git(root, 'status', '--porcelain'):
        raise ValueError('separate provider export/consumption requires a clean tracked source checkout')
    return git(root, 'rev-parse', 'HEAD').decode().strip()


def shared_context(root: Path, commit: str) -> dict[str, str]:
    # The actual SDK and shared native source bytes, not just a major version.
    paths = set(SHARED_FIXED)
    for directory in SHARED_TREES:
        files = git(root, 'ls-tree', '-r', '--name-only', '-z', commit, '--', directory)
        listed = {p.decode() for p in files.split(b'\0') if p}
        if not listed:
            raise ValueError(f'missing shared native/SDK inputs: {directory}')
        paths.update(listed)
    context = {p: sha(git(root, 'show', f'{commit}:{p}')) for p in sorted(paths)}
    epoch = 'Architecture/NativeABIEpoch.json'
    # A legacy producer has no epoch policy; it cannot match epoch 1.
    if git(root, 'ls-tree', '--name-only', commit, '--', epoch).strip():
        policy = json_at(root, commit, epoch)
        if policy.get('schemaVersion') != 1 or type(policy.get('epoch')) is not int or policy['epoch'] < 1 or policy.get('legacyBinaryAdmission') is not False:
            raise ValueError('invalid native ABI epoch policy')
        # Bind both native build entry points, not just source files and SDK
        # manifest: a changed compiler policy must invalidate old admission.
        for path in (epoch, 'Tools/generate_project.py', 'Tools/prepare_carwithin_native_unit.py'):
            context[path] = sha(git(root, 'show', f'{commit}:{path}'))
    return context


def unit_hash(entries: dict[str, str]) -> str:
    return sha(json.dumps(entries, sort_keys=True, separators=(',', ':')).encode())


def producer_identity(root: Path, commit: str) -> dict:
    if not re.fullmatch(r'[0-9a-f]{40}', commit):
        raise ValueError('provider must identify an exact Git commit')
    if git(root, 'cat-file', '-t', commit).strip() != b'commit':
        raise ValueError('provider source commit is not available in local history')
    lock = json_at(root, commit, LOCK)
    revision = json_at(root, commit, REVISION)
    manifest = json_at(root, commit, SOURCE_MANIFEST)
    if lock['manifestSHA256'] != sha(git(root, 'show', f'{commit}:{SOURCE_MANIFEST}')):
        raise ValueError('producer source manifest mismatch')
    combined = {}
    for prefix, list_key, root_key in (('provider', 'providerSources', 'sourceRoot'), ('adapter', 'hostAdapters', 'adapterRoot')):
        entries = lock[prefix + 'SHA256']
        tracked = git(root, 'ls-tree', '-r', '--name-only', '-z', commit, '--', manifest[root_key])
        paths = {p.decode() for p in tracked.split(b'\0') if p.endswith(b'.swift')}
        if paths != set(entries) or paths != set(manifest[list_key]):
            raise ValueError(f'producer source membership mismatch: {prefix}')
        combined.update(entries)
        actual = {p: sha(git(root, 'show', f'{commit}:{p}')) for p in entries}
        if not entries or actual != entries or unit_hash(entries) != lock[prefix + 'UnitSHA256']:
            raise ValueError(f'provider source {prefix} lock mismatch at {commit}')
        if revision[prefix + 'UnitSHA256'] != lock[prefix + 'UnitSHA256']:
            raise ValueError(f'provider revision {prefix} lock mismatch at {commit}')
    if unit_hash(combined) != lock['sourceUnitSHA256']:
        raise ValueError('combined producer source lock mismatch')
    return {
        'producerCommit': commit,
        'producerTree': git(root, 'rev-parse', commit + '^{tree}').decode().strip(),
        'producerRevisionID': revision['revisionID'],
        'providerUnitSHA256': lock['providerUnitSHA256'],
        'adapterUnitSHA256': lock['adapterUnitSHA256'],
        'sharedSourceHashes': shared_context(root, commit),
    }


def framework_hashes(directory: Path) -> dict[str, str]:
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError('missing independent framework directory')
    expected = {name + '.framework' for name in FRAMEWORKS}
    if {p.name for p in directory.iterdir()} != expected:
        raise ValueError('expected exactly the two independent iPhoneOS frameworks')
    hashes = {}
    for name in FRAMEWORKS:
        framework = directory / (name + '.framework')
        if not (framework / name).is_file() or not (framework / 'Modules' / (name + '.swiftmodule')).is_dir():
            raise ValueError(f'incomplete framework: {name}')
        for path in [framework, *sorted(framework.rglob('*'))]:
            if path.is_symlink():
                raise ValueError(f'unexpected symlink in flat iPhoneOS framework: {path.name}')
            if path.is_file():
                hashes[path.relative_to(directory).as_posix()] = sha(path.read_bytes())
            elif not path.is_dir():
                raise ValueError(f'unsupported framework entry: {path.name}')
    return hashes


def toolchain_text(path: Path) -> str:
    text = path.read_text(encoding='utf-8')
    if not text.strip():
        raise ValueError('empty Apple toolchain identity')
    return text


def record(root: Path, evidence: Path) -> dict:
    commit = clean_head(root)
    if (evidence / 'commit.txt').read_text().strip() != commit or (evidence / 'worktree.txt').read_text().strip():
        raise ValueError('provider build source evidence is not the current clean commit')
    if local_source_lock(root) != json.loads((root / LOCK).read_text()):
        raise ValueError('provider source lock mismatch')
    data = {'schemaVersion': 1, **producer_identity(root, commit),
            'toolchain': toolchain_text(evidence / 'toolchain.txt'),
            'frameworkHashes': framework_hashes(evidence / 'prebuilt-frameworks')}
    manifest = evidence / MANIFEST
    # Never replace evidence for another build.
    with manifest.open('x', encoding='utf-8') as file:
        json.dump(data, file, indent=2, sort_keys=True)
        file.write('\n')
    return data


def verify(root: Path, evidence: Path, host_toolchain: Path, *, require_different_provider: bool = False) -> dict:
    host_commit = clean_head(root)
    if local_source_lock(root) != json.loads((root / LOCK).read_text()):
        raise ValueError('consumer source lock mismatch')
    data = json.loads((evidence / MANIFEST).read_text())
    if not isinstance(data, dict) or data.get('schemaVersion') != 1:
        raise ValueError('unsupported provider artifact schema')
    expected = producer_identity(root, data['producerCommit'])
    if any(data.get(k) != v for k, v in expected.items()):
        raise ValueError('provider artifact does not match its exact committed source identity')
    if expected['sharedSourceHashes'] != shared_context(root, host_commit):
        raise ValueError('provider and host SDK/shared native source contexts differ')
    if data['toolchain'] != toolchain_text(host_toolchain) or data['toolchain'] != toolchain_text(evidence / 'toolchain.txt'):
        raise ValueError('provider and host Apple toolchain/SDK differ')
    if data['frameworkHashes'] != framework_hashes(evidence / 'prebuilt-frameworks'):
        raise ValueError('independent framework bytes do not match the provider manifest')
    host = producer_identity(root, host_commit)
    different = expected['providerUnitSHA256'] != host['providerUnitSHA256']
    if require_different_provider and not different:
        raise ValueError('cross-revision gate requires different actual provider source bytes, not just another host commit')
    return {'producerCommit': expected['producerCommit'], 'hostCommit': host_commit,
            'producerRevisionID': expected['producerRevisionID'], 'hostRevisionID': host['producerRevisionID'],
            'producerUnitSHA256': expected['providerUnitSHA256'], 'hostUnitSHA256': host['providerUnitSHA256'],
            'differentProviderBytes': different,
            'scope': 'source/toolchain/framework integrity admission only; Apple build, embedding, runtime and hardware are separate gates'}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    p = sub.add_parser('record'); p.add_argument('evidence', type=Path)
    p = sub.add_parser('verify'); p.add_argument('evidence', type=Path); p.add_argument('toolchain', type=Path)
    p.add_argument('--require-different-provider', action='store_true')
    args = parser.parse_args()
    try:
        result = (record(ROOT, args.evidence) if args.action == 'record' else
                  verify(ROOT, args.evidence, args.toolchain, require_different_provider=args.require_different_provider))
        print(json.dumps(result, indent=2, sort_keys=True))
    except (ValueError, KeyError, OSError, TypeError, subprocess.CalledProcessError) as exc:
        print(f'Provider artifact rejected: {exc}', file=__import__('sys').stderr)
        return 2
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
