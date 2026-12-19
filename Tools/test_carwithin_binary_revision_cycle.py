#!/usr/bin/env python3
"""Full macOS CarWithin binary replacement using two exact committed source units.

One current external Core/SDK consumer is linked once. Build the historical
provider separately, keep the current shared native owner and SDK, then run
old -> current -> old with actual provider listener and display declarations.
Requires Apple SDK. This is not the iOS product or physical vehicle gate.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from carwithin_binary_cycle import run_cycle
from native_provider_artifact import clean_head, git, producer_identity
from prepare_carwithin_native_unit import stage

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OLDER = '1bef236'
PROVIDER = 'libCarWithinNativeUnit.dylib'
SHARED = ('libDerPlayNativeBoundary.dylib', 'libDerPlayIntegrationContracts.dylib')
CONSUMER = 'CarWithinNativeConsumer'
REVIEWED_SHARED_SWAPS = {
    'App/ProjectionAudioSession.swift': (
        '64e9b954f6f605196cda92890a10c576b32ef00db71bc8008c8f766ff4a1aa1f',
        'a0ab110b40a69636c6f15f064bc65449fd470153c4c30408dcbfe263e4d4d57b',
    ),
    'App/DerPlay/Adapters/ReceiverProjectionSource.swift': (
        'e6b22114515817d6f035d3e72ff3324c6bc20c85798929df4eb4d42aac1add0f',
        'dba258c8379f4dc2da4282eb598c408e3b315217d7e21cc36f202cfde6d251bd',
    ),
}


def command(args, cwd, log):
    with log.open('wb') as stream:
        result = subprocess.run(args, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(f'command failed ({result.returncode}); see {log}')


def source_identities(root, older):
    current = clean_head(root)
    older = git(root, 'rev-parse', '--verify', older + '^{commit}').decode().strip()
    old, new = producer_identity(root, older), producer_identity(root, current)
    if old['providerUnitSHA256'] == new['providerUnitSHA256']:
        raise ValueError('selected revisions have identical provider source bytes')
    before, after = old['sharedSourceHashes'], new['sharedSourceHashes']
    changed = {p for p in before.keys() | after.keys() if before.get(p) != after.get(p)}
    allowed = {'Architecture/NativeABIEpoch.json', 'Tools/generate_project.py',
               'Tools/prepare_carwithin_native_unit.py',
               'Modules/DerPlayIntegrationContracts/Package.swift',
               'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/IntegrationABIEpoch.swift'}
    reviewed_swaps = {path for path, pair in REVIEWED_SHARED_SWAPS.items()
                      if (before.get(path), after.get(path)) == pair}
    if changed and (changed - reviewed_swaps != allowed or not (root / 'Architecture/NativeABIEpoch.json').is_file()):
        raise ValueError('unreviewed SDK/native owner source context difference: ' + ', '.join(sorted(changed)))
    if changed:
        # Historical source is rebuilt into epoch 1, not a historical binary admission.
        new['recompiledHistoricalProviderInEpoch'] = 1
        new['reviewedContextChanges'] = sorted(changed)
        new['reviewedSharedSwaps'] = sorted(reviewed_swaps)
    return old, new


def align_shared_swift(old_stage, new_stage, before, after, approved):
    if before.keys() != after.keys():
        raise ValueError('actual shared native source membership differs')
    changed = {path for path in before if before[path] != after[path]}
    if changed != set(approved):
        raise ValueError('staged shared Swift difference does not match the reviewed sources')
    relative = Path('DerPlayNativeBoundary/Sources/DerPlayNativeBoundary')
    for path in sorted(changed):
        old_file, new_file = old_stage / relative / path, new_stage / relative / path
        original, replacement = old_file.read_bytes(), new_file.read_bytes()
        observed = tuple(hashlib.sha256(data).hexdigest() for data in (original, replacement))
        if observed != (before[path], after[path]) or observed != REVIEWED_SHARED_SWAPS[path]:
            raise ValueError('staged shared Swift source hash mismatch: ' + path)
        old_file.write_bytes(replacement)
    return {path: hashlib.sha256((old_stage / relative / path).read_bytes()).hexdigest() for path in before}


def redirect_provider_sdk(text, older_root, current_root):
    # stage() resolves checkout aliases before serializing SwiftPM paths.
    def dependency(root):
        path = root.resolve() / 'Modules/DerPlayIntegrationContracts'
        return '.package(path: ' + json.dumps(str(path), ensure_ascii=False) + ')'
    old = dependency(older_root)
    if text.count(old) != 1:
        raise ValueError('historical provider SDK dependency is not the expected exact path')
    return text.replace(old, dependency(current_root))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('evidence', type=Path)
    parser.add_argument('--older', default=DEFAULT_OLDER)
    args = parser.parse_args()
    out = args.evidence.resolve()
    if out.exists() and (not out.is_dir() or any(out.iterdir())):
        parser.error('choose a fresh evidence directory')
    # The evidence path must be outside tracked source or in ignored build/.
    old, new = source_identities(ROOT, args.older)
    out.mkdir(parents=True, exist_ok=True)
    (out / 'source-identities.json').write_text(json.dumps({'baseline': old, 'upgrade': new}, indent=2) + '\n')
    if sys.platform != 'darwin' or not shutil.which('xcrun') or not shutil.which('swift'):
        (out / 'BLOCKED.txt').write_text('Actual macOS SDK/Xcode toolchain required for full native provider cycle.\n')
        print((out / 'BLOCKED.txt').read_text(), file=sys.stderr, end='')
        return 127
    command(['xcrun', '--sdk', 'macosx', '--show-sdk-version'], ROOT, out / 'sdk-version.txt')
    command(['swift', '--version'], ROOT, out / 'swift-version.txt')
    with tempfile.TemporaryDirectory(prefix='derplay-native-cycle-') as tmp:
        work = Path(tmp)
        older_root = work / 'older-source'
        # Clone only locally; detached historical checkout, no changes to the
        # current worktree, stable branch, provider lock or upstream pin.
        command(['git', 'clone', '--quiet', '--shared', '--no-checkout', str(ROOT), str(older_root)], ROOT, out / 'historical-clone.log')
        command(['git', 'checkout', '--quiet', '--detach', old['producerCommit']], older_root, out / 'historical-checkout.log')
        old_stage, new_stage = work / 'older-stage', work / 'current-stage'
        old_membership = stage(old_stage, older_root)
        new_membership = stage(new_stage, ROOT)
        for label, data in [('baseline', old_membership), ('upgrade', new_membership)]:
            (out / f'{label}-source-membership.json').write_text(json.dumps(data, indent=2) + '\n')
        if old_membership['nativeCryptoFiles'] != new_membership['nativeCryptoFiles']:
            raise ValueError('actual native source membership differs: nativeCryptoFiles')
        effective_shared = align_shared_swift(old_stage, new_stage, old_membership['sharedNativeFiles'],
                                             new_membership['sharedNativeFiles'], new.get('reviewedSharedSwaps', []))
        if effective_shared != new_membership['sharedNativeFiles']:
            raise ValueError('effective historical shared Swift sources differ from current sources')
        if new.get('recompiledHistoricalProviderInEpoch'):
            # Use the identical current SDK path in both builds, plus identical
            # current native boundary manifest and byte-verified shared sources.
            provider_manifest = old_stage / 'CarWithinNativeUnit/Package.swift'
            provider_manifest.write_text(redirect_provider_sdk(provider_manifest.read_text(), older_root, ROOT))
            shutil.copy2(new_stage / 'DerPlayNativeBoundary/Package.swift', old_stage / 'DerPlayNativeBoundary/Package.swift')
            effective = {}
            for name in ('CarWithinNativeUnit', 'DerPlayNativeBoundary'):
                manifest = old_stage / name / 'Package.swift'
                shutil.copy2(manifest, out / f'recompiled-{name}-Package.swift.txt')
                effective[name] = hashlib.sha256(manifest.read_bytes()).hexdigest()
            (out / 'recompiled-effective-context.json').write_text(json.dumps({
                'epoch': 1, 'historicalProviderCommit': old['producerCommit'],
                'sharedContextCommit': new['producerCommit'],
                'sharedContextHashes': new['sharedSourceHashes'],
                'effectiveHistoricalSharedSwiftHashes': effective_shared,
                'effectiveHistoricalManifestSHA256': effective,
                'legacyBinaryAdmission': False}, indent=2)+'\n')
        old_pkg, new_pkg = old_stage / 'CarWithinNativeUnit', new_stage / 'CarWithinNativeConsumer'
        old_build, new_build = work / 'older-build', work / 'current-build'
        def bin_path(package, scratch):
            return Path(subprocess.check_output(['swift', 'build', '--package-path', str(package), '--scratch-path', str(scratch), '--show-bin-path'], cwd=ROOT, text=True).strip())
        old_bin = bin_path(old_pkg, old_build)
        # Build134's exact MFiSAP source publicly imports the C crypto module.
        # SwiftPM creates its module map in this build directory, not Modules/.
        # Explicitly expose that same generated map to the textual-interface
        # verifier. Keep library evolution and verification enabled, and do not
        # rewrite the historical provider or copy crypto definitions into it.
        crypto_module = old_bin / 'CTDSCarKitCrypto.build'
        baseline_args = ['swift', 'build', '--package-path', str(old_pkg), '--scratch-path', str(old_build), '--product', 'CarWithinNativeUnit', '-Xswiftc', '-I', '-Xswiftc', str(crypto_module)]
        command(baseline_args, ROOT, out / 'baseline-provider-build.log')
        if not (crypto_module / 'module.modulemap').is_file():
            raise ValueError('expected SwiftPM crypto module map missing')
        (out / 'baseline-crypto-modulemap.txt').write_text((crypto_module / 'module.modulemap').read_text())
        command(['swift', 'build', '--package-path', str(new_pkg), '--scratch-path', str(new_build), '--product', CONSUMER], ROOT, out / 'upgrade-provider-and-host-build.log')
        new_bin = bin_path(new_pkg, new_build)
        for label, binary in [('baseline-provider', old_bin / PROVIDER), ('upgrade-provider', new_bin / PROVIDER), ('host', new_bin / CONSUMER)]:
            log = out / (label + '-links.txt')
            command(['xcrun', 'otool', '-L', str(binary)], ROOT, log)
            links = log.read_text()
            required = SHARED + ((PROVIDER,) if label == 'host' else ())
            if any(name not in links for name in required):
                raise ValueError('native binary does not dynamically link the required owners: ' + label)
            if 'libDerPlayCarWithinTransport.dylib' in links:
                raise ValueError('private transport leaked as a dynamic dependency: ' + label)
        baseline_runtime = work / 'baseline-runtime'; baseline_runtime.mkdir()
        for name in (CONSUMER, *SHARED):
            shutil.copy2(new_bin / name, baseline_runtime / name)
        shutil.copy2(old_bin / PROVIDER, baseline_runtime / PROVIDER)
        run_cycle(baseline_runtime, new_bin, out / 'binary-cycle', executable=CONSUMER,
                  provider=PROVIDER, shared=SHARED, loader_variable='DYLD_LIBRARY_PATH')
        # Preserve hashes and logs, not compiled binaries, in CI evidence.
        shutil.rmtree(out / 'binary-cycle' / 'runtime')
    print('PASS: rebuilt historical/current/rollback CarWithin lifecycle on one unchanged macOS Core/SDK host; legacy binary admission and iOS/device acceptance remain separate')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        print(f'FAIL: {exc}', file=sys.stderr)
        sys.exit(2)
