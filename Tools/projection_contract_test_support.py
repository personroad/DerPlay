"""Compile the real contracts module for extracted host method fixtures."""
from pathlib import Path
import re
import subprocess


def host_contract_imports(source):
    # Keep the production file's import boundary; never inject a missing import.
    return '\n'.join(re.findall(r'^import DerPlayIntegrationContracts\s*$', source, re.M)) + '\n'


def build_contracts(root, directory):
    name = 'DerPlayIntegrationContracts'
    sources = sorted((root / 'Modules' / name / 'Sources' / name).glob('*.swift'))
    assert sources
    subprocess.run(['swiftc', '-swift-version', '5', '-emit-module', '-emit-library', '-static',
                    '-module-name', name, '-emit-module-path', str(directory / (name + '.swiftmodule')),
                    *map(str, sources), '-o', str(directory / ('lib' + name + '.a'))], check=True)
    return ['-I', str(directory), '-L', str(directory), '-l' + name]
