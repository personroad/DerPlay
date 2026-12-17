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

def enforce_epoch(result, log, products, export):
    """Fail closed on the actual production compiler/interface evidence.

    SwiftPM can keep textual interfaces in Intermediates.noindex. The same
    parser used by the independent Apple owner build covers those paths.
    """
    from test_apple_abi_evolution_trial import (
        has_evolution_compile, parse_verified_interfaces, public_interfaces_for)
    build_log = log.read_text(errors='replace')
    verified = parse_verified_interfaces(build_log)
    intermediates = products.parent.parent / 'Intermediates.noindex'
    failures = []
    for name, owner in result['owners'].items():
        try:
            if not has_evolution_compile(build_log, name):
                raise ValueError('missing actual evolution compiler invocation')
            paths = public_interfaces_for(name, products, intermediates, verified)
            collected = {}
            for index, path in enumerate(paths, 1):
                destination = export / name / 'verified' / f'{index}-{path.name}'
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, destination)
                collected[str(destination.relative_to(export))] = digest(destination)
            owner['verifiedPublicInterfaces'] = collected
            descriptors = [p for rel,p in collect_public(name, products).items() if rel.endswith('.abi.json')]
            if not descriptors:
                raise ValueError('missing production ABI descriptor')
            for path in descriptors:
                if not json.loads(path.read_text()):
                    raise ValueError('empty production ABI descriptor')
        except (ValueError, OSError) as exc:
            failures.append(f'{name}: {exc}')
    if result['abiWarnings']:
        failures.append('production library-evolution warnings remain')
    if any('may have additional unknown values' in line for line in build_log.splitlines() if 'warning:' in line.lower()):
        failures.append('production Swift 6 enum forward-compatibility warnings remain')
    result['missingPublicInterfaces'] = [name for name, owner in result['owners'].items() if not owner.get('verifiedPublicInterfaces')]
    result['epochGate'] = {'epoch': 1, 'passed': not failures, 'failures': failures,
                           'scope': 'actual iPhoneOS compile flags, interfaces, descriptors and ABI warnings; not cross-toolchain or legacy ABI certification'}
    return not failures


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('log', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--require-epoch', action='store_true')
    args = parser.parse_args()
    export = args.output.parent/'abi-interfaces'
    result = audit(args.app, args.log, args.app.parent, export)
    passed = enforce_epoch(result, args.log, args.app.parent, export) if args.require_epoch else True
    args.output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
    print(f"ABI observation: {len(result['abiWarnings'])} ABI warnings, {result['warningCount']} total warning lines; no compatibility certification")
    print("Missing public interfaces: " + (", ".join(result["missingPublicInterfaces"]) or "none"))
    if not passed:
        for failure in result['epochGate']['failures']:
            print(f'ABI epoch gate: {failure}', file=sys.stderr)
        sys.exit(2)
