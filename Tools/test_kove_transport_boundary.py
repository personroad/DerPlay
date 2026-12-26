#!/usr/bin/env python3
"""Verify the extracted KOVE implementation against immutable upstream source.
This is source/compile-graph evidence, not Apple BLE/TCP or device execution.
The wire package has a separate executable Swift test suite.
"""
from pathlib import Path
import re, json, subprocess
from upstream_provenance import archive_files
ROOT = Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
base=archive_files(ROOT/manifest['baseline']['archive'])
candidate=archive_files(ROOT/manifest['latestReviewed']['archive'])
wire='Modules/DerPlayKoveProtocol/Sources/DerPlayKoveProtocol/Kove24Protocol.swift'
transport='Modules/DerPlayKoveTransport/Sources/DerPlayKoveTransport/Kove24Connection.swift'
# Exactly the old implementation after removing access-level changes and explicit public init.
source=(ROOT/wire).read_text()
normalized=re.sub(r'^(\s*)public ',r'\1',source,flags=re.M).replace('\n\n    init() {}','')
assert normalized.encode()==base['App/Kove24Protocol.swift']==candidate['App/Kove24Protocol.swift']
# Reverse the explicit seam adjustments: validate that all queue/timer/packet logic remains original.
source=(ROOT/transport).read_text()
normalized=source.replace('import DerPlayIntegrationContracts\nimport DerPlayKoveProtocol\n','')
start=normalized.index('/// AppHost converts these native transport failure categories')
end=normalized.index('public final class KoveConnection:',start)
normalized=normalized[:start]+normalized[end:]
normalized=re.sub(r'^(\s*)public ',r'\1',normalized,flags=re.M)
normalized=normalized.replace('ProjectionControlCommand','CarPlayControl')
normalized=normalized.replace('    private let makeError: (KoveTransportFailure) -> Error\n    private let controlTitle: (CarPlayControl) -> String\n','')
normalized=normalized.replace('onControl: @escaping (CarPlayControl) -> Void,\n         makeError: @escaping (KoveTransportFailure) -> Error,\n         controlTitle: @escaping (CarPlayControl) -> String) {','onControl: @escaping (CarPlayControl) -> Void) {')
normalized=normalized.replace('        self.makeError = makeError\n        self.controlTitle = controlTitle\n','')
normalized=normalized.replace('self.makeError(.closed)','TailingError.closed')
# Each injected error is created on exactly the original line.
normalized=re.sub(r'self\.makeError\(\.(timeout|protocolFailure|channel)\((.*)\)\)',r'TailingError.\1(\2)',normalized)
normalized=normalized.replace(r'\(controlTitle(control))',r'\(control.title)')
assert normalized.encode()==base['App/Kove24Connection.swift']==candidate['App/Kove24Connection.swift']
# The concrete encoder uses the new transport; restore the original error type so
# the existing catch/reconnect branches still work. SDK command type is unchanged.
output=(ROOT/'App/Kove24Output.swift').read_text(); receiver=(ROOT/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert 'import DerPlayKoveTransport' in output and 'import DerPlayKoveProtocol' in output and 'import DerPlayKoveProtocol' in receiver
assert 'self.connection = KoveConnection(' in output and 'try connection.sendH264(result.data)' in output
for case in ('case .closed: return TailingError.closed','case .timeout(let message): return TailingError.timeout(message)', 'case .protocolFailure(let message): return TailingError.protocolFailure(message)','case .channel(let name, let error): return TailingError.channel(name, error)'):
    assert case in output,case
assert 'controlTitle: { $0.title }' in output
assert 'catch let error as TailingError' in output and 'if case .closed = error' in output and 'if case .timeout = error' in output
assert 'typealias CarPlayControl = ProjectionControlCommand' in (ROOT/'App/Protocols/CarPlay/Input/CarPlayControls.swift').read_text()
assert 'self.kove24.start(localAddress:' in receiver
project=(ROOT/'DerPlay.xcodeproj/project.pbxproj').read_text()
for name in ['DerPlayKoveProtocol','DerPlayKoveTransport']:
    assert f'relativePath = Modules/{name};' in project and f'productName = {name};' in project
    data=json.loads(subprocess.check_output(['swift','package','--package-path',str(ROOT/'Modules'/name),'dump-package']))
    deps={d['identity'] for x in data['dependencies'] for d in x['fileSystem']}
    assert deps==({'derplaykoveprotocol','derplayintegrationcontracts'} if name=='DerPlayKoveTransport' else set()),deps
for old in ['App/Kove24Protocol.swift','App/Kove24Connection.swift']:
    assert not (ROOT/old).exists() and f'path = "{old}"' not in project
print('PASS: both extracted source files reduce to exact pinned originals; real output route, recoverable errors, SDK input and package graph preserved')
