#!/usr/bin/env python3
"""Observe compiled framework/interface identities and ABI warnings, not certify ABI stability."""
import hashlib
import json
from pathlib import Path
import sys

OWNERS = ('CarWithinNativeUnit', 'DerPlayIntegrationContracts', 'DerPlayNativeBoundary')

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def audit(app, log):
    owners = {}
    for name in OWNERS:
        framework = app / 'Frameworks' / (name + '.framework')
        binary = framework / name
        if not binary.is_file():
            raise ValueError(f'missing framework binary: {name}')
        interfaces = sorted(p for p in framework.rglob('*.swiftinterface') if p.is_file() and not p.name.endswith(('.private.swiftinterface', '.package.swiftinterface')))
        owners[name] = {'binarySHA256': digest(binary), 'publicInterfaces': {str(p.relative_to(framework)): digest(p) for p in interfaces}}
    warnings = [line.strip() for line in log.read_text(errors='replace').splitlines() if 'warning:' in line.lower()]
    abi = [line for line in warnings if any(key in line.lower() for key in ('library evolution', 'binary compatibility', 'library evolution support'))]
    return {'schemaVersion': 1, 'assessment': 'observation-only; ABI compatibility not certified', 'owners': owners, 'warningCount': len(warnings), 'abiWarnings': abi}

if __name__ == '__main__':
    if len(sys.argv) != 4:
        raise SystemExit('usage: audit_native_abi.py APP BUILD_LOG OUTPUT_JSON')
    app, log, output = map(Path, sys.argv[1:])
    result = audit(app, log)
    output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
    print(f"ABI observation: {len(result['abiWarnings'])} ABI warnings, {result['warningCount']} total warning lines; no compatibility certification")
