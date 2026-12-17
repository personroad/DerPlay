#!/usr/bin/env python3
"""Observe compiled framework/interface identities and ABI warnings, not certify ABI stability."""
import hashlib
import json
import shutil
from pathlib import Path
import sys

OWNERS = ('CarWithinNativeUnit', 'DerPlayIntegrationContracts', 'DerPlayNativeBoundary')

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def collect_public(module, products):
    """Only paths belonging to the named compiled module; no private/SPI files."""
    results = {}
    for directory in (products/(module+'.framework'), products/'PackageFrameworks'/(module+'.framework'), products/(module+'.swiftmodule')):
        if directory.is_dir():
            for path in sorted(directory.rglob('*')):
                if path.is_file() and (path.name.endswith('.abi.json') or (path.name.endswith('.swiftinterface') and not path.name.endswith(('.private.swiftinterface', '.package.swiftinterface')))):
                    results[str(path.relative_to(products))] = path
    # Some SwiftPM versions emit standalone textual module files in products/.
    for suffix in ('.swiftinterface', '.abi.json'):
        path = products/(module+suffix)
        if path.is_file(): results[path.name]=path
    return results


def audit(app, log, products=None, export=None):
    owners = {}
    for name in OWNERS:
        framework = app / 'Frameworks' / (name + '.framework')
        binary = framework / name
        if not binary.is_file():
            raise ValueError(f'missing framework binary: {name}')
        interfaces = sorted(p for p in framework.rglob('*.swiftinterface') if p.is_file() and not p.name.endswith(('.private.swiftinterface', '.package.swiftinterface')))
        owner = {'binarySHA256': digest(binary), 'publicInterfaces': {str(p.relative_to(framework)): digest(p) for p in interfaces}}
        # The copy/strip phase may omit interfaces from the shipped app. Inspect
        # unembedded build-product frameworks too, without claiming compatibility.
        if products is not None:
            files = collect_public(name, products)
            owner['buildProductInterfaces'] = {rel: digest(path) for rel,path in files.items() if rel.endswith('.swiftinterface')}
            owner['buildProductABIDescriptors'] = {rel: digest(path) for rel,path in files.items() if rel.endswith('.abi.json')}
            if export is not None:
                for rel,path in files.items():
                    destination = export/name/'products'/rel
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(path, destination)
        if export is not None:
            for path in interfaces:
                destination = export/name/'embedded'/path.relative_to(framework)
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, destination)
        owners[name] = owner
    warnings = [line.strip() for line in log.read_text(errors='replace').splitlines() if 'warning:' in line.lower()]
    abi = [line for line in warnings if any(key in line.lower() for key in ('library evolution', 'binary compatibility', 'library evolution support'))]
    return {'schemaVersion': 1, 'assessment': 'observation-only; ABI compatibility not certified', 'owners': owners, 'missingPublicInterfaces': [name for name, item in owners.items() if not (item['publicInterfaces'] or item.get('buildProductInterfaces'))], 'warningCount': len(warnings), 'abiWarnings': abi}

if __name__ == '__main__':
    if len(sys.argv) != 4:
        raise SystemExit('usage: audit_native_abi.py APP BUILD_LOG OUTPUT_JSON')
    app, log, output = map(Path, sys.argv[1:])
    result = audit(app, log, app.parent, output.parent/'abi-interfaces')
    output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
    print(f"ABI observation: {len(result['abiWarnings'])} ABI warnings, {result['warningCount']} total warning lines; no compatibility certification")
    print("Missing public interfaces: " + (", ".join(result["missingPublicInterfaces"]) or "none"))
