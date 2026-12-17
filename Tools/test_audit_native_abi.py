#!/usr/bin/env python3
from pathlib import Path
from tempfile import TemporaryDirectory
from audit_native_abi import audit, OWNERS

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
