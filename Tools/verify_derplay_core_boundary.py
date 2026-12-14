#!/usr/bin/env python3
"""Verify autonomous core local package graph and source imports."""
import json, re, subprocess
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
for name, expected in [('DerPlayCore', {'derplayintegrationcontracts'}), ('DerPlayIntegrationContracts', set())]:
    package = ROOT / 'Modules' / name
    manifest = json.loads(subprocess.check_output(['swift', 'package', '--package-path', str(package), 'dump-package']))
    dependencies = set()
    for entry in manifest['dependencies']:
        assert set(entry) == {'fileSystem'}, entry
        for item in entry['fileSystem']:
            assert Path(item['path']).resolve() == ROOT / 'Modules' / 'DerPlayIntegrationContracts', item
            dependencies.add(item['identity'])
    assert dependencies == expected, (name, dependencies)
    for source in (package / 'Sources').rglob('*.swift'):
        imports = set(re.findall(r'^\s*(?:@\w+\s+)?import\s+(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?(\w+)', source.read_text(), re.M))
        assert imports <= {'Foundation', 'DerPlayIntegrationContracts'}, (source, imports)
receiver = (ROOT / 'App/NativeReceiver.swift').read_text()
assert 'import DerPlayCore' in receiver and 'private let runtime = DerPlayRuntime()' in receiver
assert 'private var generation: UUID { runtime.generation }' in receiver
assert 'runtime.runOutputActions(order: ReceiverOutputRegistry.startupOrder, actions: providers)' in receiver
assert 'private let sessionManager = SessionManager<NWConnection, SessionState>' in receiver
assert 'sessionManager.admit(' in receiver and 'sessionManager.shutdown(' in receiver
assert 'private var connections:' not in receiver and 'private var sessions:' not in receiver
assert 'makeProjectionRouter(configuration:' in receiver and 'router.register(provider: provider)' in receiver
assert 'projectionFrames.publish(frame)' in receiver and 'source.connect(to: media' in receiver
assert 'AudioRouter<AVAudioPCMBuffer>' in receiver
bms = (ROOT / 'App/ANTBMSClient.swift').read_text()
assert 'VehicleDataHub<ANTBMSSample>' in bms and 'return vehicleData.sample(' in bms
controls = (ROOT / 'App/CarPlayControls.swift').read_text()
assert 'struct TouchSlots' not in controls and 'typealias TouchPoint = DerPlayCore.TouchPoint' in controls
project = (ROOT / 'TDSCarKit.xcodeproj/project.pbxproj').read_text()
assert 'relativePath = Modules/DerPlayCore;' in project and 'productName = DerPlayCore;' in project
print('PASS: standalone DerPlayCore and SDK local dependency graph, source imports and actual receiver wiring')
