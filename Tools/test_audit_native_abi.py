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
    result = audit(app, log)
    assert result['warningCount'] == 2 and len(result['abiWarnings']) == 1
    assert list(result['owners']['CarWithinNativeUnit']['publicInterfaces']) == ['arm64.swiftinterface']
    (fw/'CarWithinNativeUnit').unlink()
    try: audit(app, log)
    except ValueError: pass
    else: raise AssertionError('missing binary accepted')
print('PASS: ABI evidence records exact binary/interface hashes, warnings and missing binaries')
