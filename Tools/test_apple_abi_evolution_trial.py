#!/usr/bin/env python3
"""Build committed iPhoneOS evolution owners and collect verified public interfaces.

An isolated clone uses the normal production settings; no historical ABI certification.
"""
from pathlib import Path
import argparse
import hashlib
import json
import re
import shlex
import shutil
import subprocess
import tempfile
import sys

from audit_native_abi import OWNERS, collect_public

ROOT = Path(__file__).resolve().parents[1]
TARGET = 'arm64-apple-ios16.0'
SDK_MODULE = 'DerPlayIntegrationContracts'


def run(args, cwd, log):
    with log.open('w') as f:
        subprocess.run(args, cwd=cwd, stdout=f, stderr=subprocess.STDOUT, check=True)


def parse_verified_interfaces(build_log):
    """Return public .swiftinterface paths named by Xcode's verification steps."""
    result = {}
    for line in build_log.splitlines():
        if 'SwiftVerifyEmittedModuleInterface' not in line:
            continue
        try:
            tokens = shlex.split(line)
        except ValueError:
            continue
        for token in tokens:
            if not token.endswith('.swiftinterface') or '/' not in token:
                continue
            path = Path(token)
            name = path.name
            if name.endswith(('.private.swiftinterface', '.package.swiftinterface')):
                continue
            module = name[:-len('.swiftinterface')]
            result.setdefault(module, []).append(path)
    # Stable de-duplication; Xcode may mention a path in both task and command output.
    return {name: list(dict.fromkeys(paths)) for name, paths in result.items()}


def argument_value(arguments, option):
    if arguments.count(option) == 1:
        index = arguments.index(option) + 1
        if index < len(arguments):
            return arguments[index]
    return ''


def has_evolution_compile(build_log, module):
    """Require the actual Swift compiler invocation for this module to carry the flag."""
    for line in build_log.splitlines():
        if 'swiftc' not in line:
            continue
        try:
            command = shlex.split(line)
        except ValueError:
            continue
        for index, token in enumerate(command):
            if Path(token).name == 'swiftc':
                arguments = command[index + 1:]
                if argument_value(arguments, '-module-name') == module and '-enable-library-evolution' in arguments:
                    return True
    return False


def verify_interface(path, module, target=TARGET):
    text = path.read_text(errors='replace')
    flags = next((line for line in text.splitlines() if line.startswith('// swift-module-flags:')), '')
    if not flags:
        raise ValueError(f'missing swift-module-flags header: {module}: {path}')
    arguments = shlex.split(flags.partition(':')[2])
    if '-enable-library-evolution' not in arguments:
        raise ValueError(f'interface was not emitted with library evolution: {module}: {path}')
    actual_target = argument_value(arguments, '-target')
    if re.sub(r'(?:\.0)+$', '', actual_target) != re.sub(r'(?:\.0)+$', '', target):
        raise ValueError(f'interface target mismatch for {module}: expected {target}; got {flags}')
    if argument_value(arguments, '-module-name') != module:
        raise ValueError(f'interface module identity mismatch: expected {module}: {path}')
    return text


def public_interfaces_for(module, products, intermediates, verified):
    """Merge product interfaces with the exact public interface paths Xcode verified.

    SwiftPM package targets may leave their public interface in Intermediates.noindex
    instead of copying it into PackageFrameworks. Native Xcode targets commonly expose
    both an intermediate and a framework-product copy.
    """
    verified_paths = verified.get(module, [])
    if not any(path.is_file() for path in verified_paths):
        raise ValueError(f'Xcode did not verify an available public interface for {module}')
    candidates = list(verified_paths)
    for relative, path in collect_public(module, products).items():
        if relative.endswith('.swiftinterface'):
            candidates.append(path)
    for path in intermediates.rglob(module + '.swiftinterface'):
        if path.name.endswith(('.private.swiftinterface', '.package.swiftinterface')):
            continue
        candidates.append(path)
    unique = []
    seen = set()
    for path in candidates:
        try:
            resolved = path.resolve(strict=True)
        except FileNotFoundError:
            continue
        if resolved.is_file() and resolved not in seen:
            seen.add(resolved)
            unique.append(resolved)
    if not unique:
        raise ValueError(f'missing public interface for {module} in products and intermediates')
    for path in unique:
        verify_interface(path, module)
    return unique


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('evidence', type=Path)
    args = parser.parse_args()
    out = args.evidence.resolve()
    out.mkdir(parents=True, exist_ok=False)
    if sys.platform != 'darwin' or not shutil.which('xcodebuild') or not shutil.which('xcrun'):
        (out / 'BLOCKED.txt').write_text('Real Apple Xcode and iPhoneOS SDK required; this trial is not simulated.\n')
        return 127
    if subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT):
        raise ValueError('clean committed source required')
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    (out / 'commit.txt').write_text(commit + '\n')

    with tempfile.TemporaryDirectory(prefix='derplay-abi-epoch-') as tmp:
        work = Path(tmp)
        clone = work / 'source'
        derived = work / 'derived'
        run(['git', 'clone', '--quiet', '--no-checkout', '--shared', str(ROOT), str(clone)], ROOT, out / 'clone.log')
        run(['git', 'checkout', '--quiet', '--detach', commit], clone, out / 'checkout.log')

        # Build the committed production settings in a disposable checkout.
        manifest = clone / 'Modules/DerPlayIntegrationContracts/Package.swift'
        (out / 'trial-package.swift.txt').write_text(manifest.read_text())

        run(['python3', 'Tools/generate_project.py', '--native-link', 'bundled'], clone, out / 'generate.log')
        run(['xcodebuild', '-version'], clone, out / 'xcode-version.txt')
        run([
            'xcodebuild', '-project', 'TDSCarKit-NativeCandidate.xcodeproj',
            '-scheme', 'CarWithinNativeUnit', '-configuration', 'Release',
            '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
            '-derivedDataPath', str(derived), 'CODE_SIGNING_ALLOWED=NO',
            'CODE_SIGNING_REQUIRED=NO', '-showBuildTimingSummary', 'build'
        ], clone, out / 'build.log')

        products = derived / 'Build/Products/Release-iphoneos'
        intermediates = derived / 'Build/Intermediates.noindex'
        build_log = (out / 'build.log').read_text(errors='replace')
        verified = parse_verified_interfaces(build_log)
        sdk_path = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
        (out / 'iphoneos-sdk-path.txt').write_text(sdk_path + '\n')

        owners = {}
        for name in OWNERS:
            if not has_evolution_compile(build_log, name):
                raise ValueError(f'actual Swift compiler invocation lacks -enable-library-evolution: {name}')
            interfaces = public_interfaces_for(name, products, intermediates, verified)
            owner_dir = out / 'interfaces' / name
            owner_dir.mkdir(parents=True, exist_ok=True)
            interface_evidence = []
            for index, path in enumerate(interfaces, 1):
                filename = f'{name}-{index}.swiftinterface'
                destination = owner_dir / filename
                shutil.copy2(path, destination)
                interface_evidence.append({
                    'file': str(destination.relative_to(out)),
                    'sha256': digest(destination),
                    'sourceLocation': 'verified-build-output' if path in verified.get(name, []) else 'framework-or-intermediate-copy'
                })
            owners[name] = {'publicInterfaces': interface_evidence, 'compileFlagVerified': True}

        # SwiftPM dependency builds may suppress dependency diagnostics. Compile the exact
        # SDK sources directly with the same iPhoneOS target and warnings-as-errors so its
        # own source warnings cannot disappear behind SwiftPM's dependency suppression.
        sdk_sources = sorted((clone / f'Modules/{SDK_MODULE}/Sources/{SDK_MODULE}').glob('*.swift'))
        if not sdk_sources:
            raise ValueError('no SDK sources found for direct iPhoneOS warning audit')
        direct_sdk = work / 'direct-sdk'
        direct_sdk.mkdir()
        direct_interface = direct_sdk / f'{SDK_MODULE}.swiftinterface'
        direct_module = direct_sdk / f'{SDK_MODULE}.swiftmodule'
        run([
            'xcrun', 'swiftc', '-swift-version', '5', '-target', TARGET, '-sdk', sdk_path,
            '-O', '-warnings-as-errors', '-enable-library-evolution', '-emit-library',
            '-emit-module', '-module-name', SDK_MODULE,
            '-emit-module-path', str(direct_module),
            '-emit-module-interface-path', str(direct_interface),
            '-module-cache-path', str(direct_sdk / 'ModuleCache'),
            '-DSWIFT_PACKAGE', *map(str, sdk_sources),
            '-o', str(direct_sdk / f'lib{SDK_MODULE}.dylib')
        ], clone, out / 'sdk-direct-warnings-as-errors.log')
        verify_interface(direct_interface, SDK_MODULE)
        shutil.copy2(direct_interface, out / 'interfaces' / SDK_MODULE / f'{SDK_MODULE}-direct-warnings-as-errors.swiftinterface')

        # Produce iPhoneOS-targeted API and ABI descriptors for each actual module.
        # These are evidence for the new evolution epoch, not a legacy binary guarantee.
        framework_dirs = [products, products / 'PackageFrameworks']
        include_dirs = [products, products / 'PackageFrameworks', direct_sdk]
        digester = ['xcrun', 'swift-api-digester']
        for name in OWNERS:
            module_dir = out / 'digester' / name
            module_dir.mkdir(parents=True, exist_ok=True)
            for kind in ('api', 'abi'):
                output = module_dir / f'{name}-{kind}.json'
                command = [
                    *digester, '-dump-sdk', *(['-abi'] if kind == 'abi' else []),
                    '-abort-on-module-fail', '-avoid-location', '-avoid-tool-args',
                    '-swift-version', '5', '-target', TARGET, '-sdk', sdk_path,
                    '-module', name, '-use-interface-for-module', name,
                    '-module-cache-path', str(work / 'digester-module-cache'), '-o', str(output)
                ]
                for directory in include_dirs:
                    if directory.exists():
                        command.extend(['-I', str(directory)])
                for directory in framework_dirs:
                    if directory.exists():
                        command.extend(['-F', str(directory)])
                run(command, clone, module_dir / f'{name}-{kind}.log')
                parsed = json.loads(output.read_text())
                if not parsed:
                    raise ValueError(f'empty {kind.upper()} descriptor for {name}')
            owners[name]['apiDescriptor'] = {
                'file': str((module_dir / f'{name}-api.json').relative_to(out)),
                'sha256': digest(module_dir / f'{name}-api.json')
            }
            owners[name]['abiDescriptor'] = {
                'file': str((module_dir / f'{name}-abi.json').relative_to(out)),
                'sha256': digest(module_dir / f'{name}-abi.json')
            }

        warnings = [line.strip() for line in build_log.splitlines() if 'warning:' in line.lower()]
        abi_warnings = [line for line in warnings if any(key in line.lower() for key in ('library evolution', 'binary compatibility', 'library evolution support'))]
        swift6_forward_warnings = [line for line in warnings if 'may have additional unknown values' in line.lower()]
        (out / 'summary.json').write_text(json.dumps({
            'commit': commit,
            'target': TARGET,
            'xcodeVersion': (out / 'xcode-version.txt').read_text().strip(),
            'trialOnly': False,
            'scope': 'committed production owner configuration; separate evidence build',
            'owners': owners,
            'xcodeWarnings': warnings,
            'abiWarnings': abi_warnings,
            'swift6ForwardCompatibilityWarnings': swift6_forward_warnings,
            'assessment': 'iPhoneOS evolution-epoch compile, public interfaces and API/ABI descriptors; does not certify compatibility with historical non-resilient binaries'
        }, indent=2) + '\n')
        if abi_warnings:
            raise ValueError('trial still has library-evolution warnings; see summary.json')
        if swift6_forward_warnings:
            raise ValueError('Swift 6 forward-compatibility warnings remain; see summary.json')

    print('PASS: actual iPhoneOS evolution build for all three owners, verified public interfaces, direct SDK warnings-as-errors compile, and API/ABI descriptors; legacy binary compatibility remains separate')
    return 0


if __name__ == '__main__':
    sys.exit(main())
