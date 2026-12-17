#!/usr/bin/env python3
"""Exercise actual independent provider replacement without relinking the consumer.

The caller supplies independently compiled runtime directories. Keep the host,
SDK and shared native owner byte-identical across baseline/upgrade/rollback.
No installed product or repository source is modified.
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path


def digest(path: Path) -> str:
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest() if hasattr(hashlib, 'file_digest') else hashlib.sha256(f.read()).hexdigest()


def run_cycle(baseline: Path, candidate: Path, evidence: Path, *, executable: str,
              provider: str, shared: tuple[str, ...], loader_variable: str,
              expected_variable: str = 'DERPLAY_EXPECTED_PROVIDER_LIBRARY') -> dict:
    """Swap one real library in a disposable runtime; always restore the baseline.

    The executable must itself verify the expected loaded provider image path.
    A successful exit without the image verification marker is not acceptance.
    """
    baseline, candidate, evidence = (p.resolve() for p in (baseline, candidate, evidence))
    names = (executable, provider, *shared)
    if len(set(names)) != len(names) or any(Path(n).name != n for n in names):
        raise ValueError('runtime names must be unique leaf names')
    if evidence.exists():
        raise ValueError('choose a fresh binary cycle evidence directory')
    for name in names:
        if not (baseline / name).is_file():
            raise ValueError(f'missing baseline runtime binary: {name}')
    if not (candidate / provider).is_file():
        raise ValueError('missing independently built candidate provider binary')
    old_hash, new_hash = digest(baseline / provider), digest(candidate / provider)
    if old_hash == new_hash:
        raise ValueError('provider binary bytes are identical; this is not a replacement')
    evidence.mkdir(parents=True)
    runtime = evidence / 'runtime'
    runtime.mkdir()
    for name in names:
        shutil.copy2(baseline / name, runtime / name)
    fixed = {name: digest(runtime / name) for name in (executable, *shared)}
    result = {'fixedRuntimeSHA256': fixed, 'baselineProviderSHA256': old_hash,
              'candidateProviderSHA256': new_hash, 'phases': {}}
    env = dict(os.environ)
    # Do not inherit a second search path or injected libraries that could hide
    # which binary was loaded. The consumer separately verifies dyld's image.
    for key in ('DYLD_LIBRARY_PATH', 'DYLD_FALLBACK_LIBRARY_PATH', 'DYLD_FRAMEWORK_PATH',
                'DYLD_FALLBACK_FRAMEWORK_PATH', 'DYLD_INSERT_LIBRARIES', 'LD_LIBRARY_PATH', 'LD_PRELOAD'):
        env.pop(key, None)
    env[loader_variable] = str(runtime)
    env[expected_variable] = str(runtime / provider)

    def phase(label: str, expected: str) -> bool:
        if {name: digest(runtime / name) for name in fixed} != fixed:
            raise ValueError('host or shared runtime changed during provider replacement')
        if digest(runtime / provider) != expected:
            raise ValueError('installed provider bytes differ from the selected revision')
        log = evidence / f'{label}.log'
        try:
            with log.open('wb') as output:
                proc = subprocess.run([str(runtime / executable)], cwd=runtime, env=env,
                                      stdout=output, stderr=subprocess.STDOUT, timeout=90)
            status = proc.returncode
        except subprocess.TimeoutExpired:
            status = 124
        verified = b'PASS: expected provider image loaded' in log.read_bytes()
        unchanged = ({name: digest(runtime / name) for name in fixed} == fixed and
                     digest(runtime / provider) == expected)
        result['phases'][label] = {'exitCode': status, 'expectedImageVerified': verified,
                                   'providerSHA256': expected, 'runtimeUnchanged': unchanged}
        return status == 0 and verified and unchanged

    def install(source: Path) -> None:
        temporary = runtime / (provider + '.incoming')
        shutil.copy2(source, temporary)
        os.replace(temporary, runtime / provider)

    passed = False
    try:
        baseline_ok = phase('baseline', old_hash)
        if baseline_ok:
            install(candidate / provider)
            upgrade_ok = phase('upgrade', new_hash)
        else:
            upgrade_ok = False
    finally:
        # Never leave the disposable runtime with the candidate installed, even
        # on dyld failure, timeout or a failing candidate lifecycle assertion.
        install(baseline / provider)
        rollback_ok = phase('rollback', old_hash)
        passed = bool(baseline_ok if 'baseline_ok' in locals() else False) and bool(upgrade_ok if 'upgrade_ok' in locals() else False) and rollback_ok
        result['passed'] = passed
        (evidence / 'cycle.json').write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
    if not passed:
        raise RuntimeError('binary revision cycle failed; see phase logs and cycle.json')
    return result
