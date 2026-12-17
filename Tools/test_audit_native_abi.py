#!/usr/bin/env python3
from pathlib import Path
from tempfile import TemporaryDirectory
from audit_native_abi import audit, enforce_epoch, OWNERS

with TemporaryDirectory() as tmp:
    root = Path(tmp); app = root/'App.app'; log = root/'build.log'
    for name in OWNERS:
        fw = app/'Frameworks'/(name+'.framework'); fw.mkdir(parents=True)
        (fw/name).write_bytes(name.encode())
    fw = app/'Frameworks'/'CarWithinNativeUnit.framework'
    (fw/'arm64.swiftinterface').write_text('public struct Fixture {}')
    (fw/'arm64.private.swiftinterface').write_text('private')
    log.write_text('warning: module was not compiled with library evolution support\nwarning: unused variable\n')
    prod = root/'Products'; module = prod/'CarWithinNativeUnit.framework'/'Modules'/'CarWithinNativeUnit.swiftmodule'; module.mkdir(parents=True)
    (module/'arm64-apple-ios.swiftinterface').write_text('public struct Fixture {}')
    (module/'arm64-apple-ios.abi.json').write_text('{}')
    result = audit(app, log, prod, root/'export')
    assert result['warningCount'] == 2 and len(result['abiWarnings']) == 1
    assert list(result['owners']['CarWithinNativeUnit']['publicInterfaces']) == ['arm64.swiftinterface']
    assert len(result['owners']['CarWithinNativeUnit']['buildProductInterfaces']) == 1
    assert not result['owners']['DerPlayNativeBoundary']['buildProductInterfaces']
    assert len(result['owners']['CarWithinNativeUnit']['buildProductABIDescriptors']) == 1
    assert set(result['missingPublicInterfaces']) == {'DerPlayNativeBoundary','DerPlayIntegrationContracts'}
    assert len(list((root/'export').rglob('*.swiftinterface'))) == 2
    assert len(list((root/'export').rglob('*.abi.json'))) == 1
    (fw/'CarWithinNativeUnit').unlink()
    try: audit(app, log)
    except ValueError: pass
    else: raise AssertionError('missing binary accepted')
print('PASS: ABI evidence records exact binary/interface hashes, warnings and missing binaries')

# Actual production gate rejects missing flags/interfaces/descriptors and ABI warnings.
with TemporaryDirectory() as tmp:
    root = Path(tmp); products = root/'Build/Products/Release-iphoneos'; app = products/'TDSCarKit.app'
    log = root/'build.log'; export = root/'export'; lines = []
    for name in OWNERS:
        fw = app/'Frameworks'/(name+'.framework'); fw.mkdir(parents=True); (fw/name).write_bytes(name.encode())
        module = products/(name+'.swiftmodule'); module.mkdir(parents=True)
        interface = module/'arm64-apple-ios.swiftinterface'
        interface.write_text(f'// swift-module-flags: -target arm64-apple-ios16.0 -enable-library-evolution -module-name {name}\npublic struct Fixture {{}}\n')
        # Xcode verification paths may be in Intermediates rather than Products.
        intermediate = root/'Build/Intermediates.noindex'/name/(name+'.swiftinterface'); intermediate.parent.mkdir(parents=True); intermediate.write_bytes(interface.read_bytes())
        (module/'arm64-apple-ios.abi.json').write_text('{"ABIRoot":{"kind":"Root"}}')
        lines.extend([f'SwiftVerifyEmittedModuleInterface {intermediate}', f'swiftc -module-name {name} -enable-library-evolution'])
    log.write_text('\n'.join(lines))
    result = audit(app, log, products, export); assert enforce_epoch(result, log, products, export)
    assert result['epochGate']['passed'] and not result['missingPublicInterfaces']
    assert all(len(owner['verifiedPublicInterfaces']) == 2 for owner in result['owners'].values())
    for name in OWNERS:
        path = products/(name+'.swiftmodule')/'arm64-apple-ios.abi.json'; before = path.read_bytes(); path.unlink()
        result = audit(app, log, products, export); assert not enforce_epoch(result, log, products, export)
        assert any(name in failure and 'descriptor' in failure for failure in result['epochGate']['failures']); path.write_bytes(before)
    log.write_text('\n'.join(lines[1:])); result = audit(app, log, products, export); assert not enforce_epoch(result, log, products, export)
    log.write_text('\n'.join(lines)+'\nwarning: module was not compiled with library evolution support'); result = audit(app, log, products, export); assert not enforce_epoch(result, log, products, export)
print('PASS: production ABI epoch admission rejects missing verification, missing descriptors and ABI warnings (synthetic fixtures only)')
