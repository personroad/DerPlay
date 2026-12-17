#!/usr/bin/env python3
"""Verify exported provider ownership in actual `nm -gU` evidence.

Swift may encode repeated identifiers as substitutions in mangled names;
inspect the toolchain's demangled output, never infer ownership from raw text.
"""
import argparse
from pathlib import Path
import re
import shutil
import subprocess

ENTRY = re.compile(r'\bCarWithinProviderEntry\b')
FACTORY = re.compile(r'^\s*[0-9a-fA-F]+\s+T\s+static CarWithinNativeUnit\.CarWithinProviderEntry\.make\(', re.M)


def demangle(path):
    command = ['xcrun', 'swift-demangle'] if shutil.which('xcrun') else ['swift-demangle']
    result = subprocess.run(command, input=path.read_text(), text=True, capture_output=True, check=True)
    # Preserve original nm evidence separately; record the decoded form as well.
    path.with_name(path.stem + '-demangled.txt').write_text(result.stdout)
    return result.stdout


def verify(app, shared, provider=None):
    for path in (app, shared):
        if ENTRY.search(demangle(path)):
            raise ValueError(f'Provider entry duplicated outside provider: {path.name}')
    if provider is not None:
        if not FACTORY.search(demangle(provider)):
            raise ValueError('Missing exported CarWithinNativeUnit.CarWithinProviderEntry.make factory')
    print('PASS: demangled provider entry ownership and exported factory' if provider else
          'PASS: no provider entry in engine-absent App or shared boundary')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('shared', type=Path)
    parser.add_argument('provider', type=Path, nargs='?')
    args = parser.parse_args()
    try:
        verify(args.app, args.shared, args.provider)
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'Provider symbol gate failed: {exc}\n')
