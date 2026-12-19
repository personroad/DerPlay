#!/usr/bin/env python3
"""Portable tests for Xcode ABI interface discovery and evolution evidence."""
from pathlib import Path
from tempfile import TemporaryDirectory
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_apple_abi_evolution_trial import parse_verified_interfaces, has_evolution_compile, verify_interface, public_interfaces_for

MODULES = ('DerPlayIntegrationContracts', 'DerPlayNativeBoundary', 'CarWithinNativeUnit')

with TemporaryDirectory() as tmp:
    root = Path(tmp)
    products = root / 'Build/Products/Release-iphoneos'
    intermediates = root / 'Build/Intermediates.noindex'
    lines = []
    expected = {}
    for module in MODULES:
        target_dir = intermediates / f'{module}.build/Release-iphoneos/{module}.build/Objects-normal/arm64'
        target_dir.mkdir(parents=True)
        interface = target_dir / f'{module}.swiftinterface'
        interface.write_text(
            '// swift-interface-format-version: 1.0\n'
            f'// swift-module-flags: -target arm64-apple-ios16.0 -enable-library-evolution -swift-version 5 -module-name {module}\n'
            'public struct Fixture {}\n'
        )
        lines.append(f'SwiftVerifyEmittedModuleInterface normal arm64 Verifying\\ emitted\\ module\\ interface\\ {module}.swiftinterface {interface} (in target {module})')
        lines.append(f'builtin-SwiftDriver -- /toolchain/swiftc -module-name {module} -enable-library-evolution -target arm64-apple-ios16.0')
        expected[module] = interface
    # Product and intermediate copies must be merged without accepting private interfaces.
    framework_module = products / 'CarWithinNativeUnit.framework/Modules/CarWithinNativeUnit.swiftmodule'
    framework_module.mkdir(parents=True)
    product_interface = framework_module / 'arm64-apple-ios.swiftinterface'
    product_interface.write_text(expected['CarWithinNativeUnit'].read_text())
    (framework_module / 'arm64.private.swiftinterface').write_text('private')

    log = '\n'.join(lines)
    verified = parse_verified_interfaces(log)
    for module in MODULES:
        assert has_evolution_compile(log, module)
        assert expected[module] in verified[module]
        candidates = public_interfaces_for(module, products, intermediates, verified)
        assert expected[module] in candidates
        assert all(not path.name.endswith(('.private.swiftinterface', '.package.swiftinterface')) for path in candidates)
    assert product_interface in public_interfaces_for('CarWithinNativeUnit', products, intermediates, verified)

    module = 'CarWithinNativeUnit'
    bad = root / 'bad.swiftinterface'
    for target, name, evolution in (
        ('arm64-apple-ios16.0', module, ''),
        ('arm64-apple-ios16.0-simulator', module, '-enable-library-evolution'),
        ('arm64-apple-ios16.0-macabi', module, '-enable-library-evolution'),
        ('arm64-apple-ios160', module, '-enable-library-evolution'),
        ('arm64-apple-ios16.0', module + 'Tests', '-enable-library-evolution'),
    ):
        bad.write_text(f'// swift-module-flags: -target {target} {evolution} -module-name {name}\n')
        try:
            verify_interface(bad, module)
        except ValueError:
            pass
        else:
            raise AssertionError(f'mismatched interface was accepted: {target}, {name}, {evolution}')

    for command in (
        f'swiftc -module-name {module} -target arm64-apple-ios16.0',
        f'swiftc -module-name {module}Tests -enable-library-evolution',
        f'swiftc -module-name {module} -enable-library-evolution-disabled',
        f'not-swiftc -module-name {module} -enable-library-evolution',
    ):
        assert not has_evolution_compile(command, module), command
    expected[module].unlink()
    try:
        public_interfaces_for(module, products, intermediates, verified)
    except ValueError:
        pass
    else:
        raise AssertionError('unverified Products copy masked missing verified interface')
print('PASS: SwiftPM intermediate and Xcode framework interface discovery; private interfaces excluded; evolution flags and iPhoneOS target verified')
