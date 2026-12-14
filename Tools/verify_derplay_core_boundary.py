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
transport_package = ROOT / 'Modules/DerPlayCarWithinTransport'
transport_manifest = json.loads(subprocess.check_output(['swift', 'package', '--package-path', str(transport_package), 'dump-package']))
assert transport_manifest['dependencies'] == [], 'transport must not import concrete app or core modules'
for source in (transport_package / 'Sources').rglob('*.swift'):
    imports = set(re.findall(r'^\s*import\s+(\w+)', source.read_text(), re.M))
    assert imports <= {'Foundation', 'Network'}, (source, imports)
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
transport = (ROOT / 'Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift').read_text()
assert 'private let listenerResource = ListenerResource<CarWithinControlListener>()' in receiver
assert 'listenerResource.install(provider)' in receiver and 'provider.start(port: port)' in receiver
assert 'self.isCurrent(), self.listener === candidate' in transport
assert 'NWListener(using:' not in receiver and 'NetService(domain:' not in receiver
assert 'runtime.invalidateGeneration(); listenerResource.cancel { $0.stop() }' in receiver
assert 'private var previewFlow = LocalPreviewFlow()' in receiver and 'previewFlow.admit(isKeyFrame:' in receiver and 'previewFlow.consumed()' in receiver
assert 'keyFrameRecovery.request(' in receiver and 'keyFrameRecovery.recordAttempt(' in receiver and 'keyFrameRecovery.arrived(' in receiver
assert 'inputState.configure(width:' in receiver and 'inputState.update(source:' in receiver and 'inputState.consumeLocalTap()' in receiver
for old_state in ['private var localInFlight', 'private var localSkipping', 'private var keyframeWantedSince', 'private var touchSlots', 'private var displaySize', 'private var listener:']:
    assert old_state not in receiver, old_state
bms = (ROOT / 'App/ANTBMSClient.swift').read_text()
assert 'VehicleDataHub<ANTBMSSample>' in bms and 'return vehicleData.sample(' in bms
assert 'private let selectionStore: VehicleSelectionStore' in bms and 'selectionStore.save(id:' in bms and 'selectionStore.clearSelection()' in bms
assert 'private let defaults: UserDefaults' not in bms
controls = (ROOT / 'App/CarPlayControls.swift').read_text()
assert 'struct TouchSlots' not in controls and 'typealias TouchPoint = DerPlayCore.TouchPoint' in controls
project = (ROOT / 'TDSCarKit.xcodeproj/project.pbxproj').read_text()
assert 'relativePath = Modules/DerPlayCore;' in project and 'productName = DerPlayCore;' in project
print('PASS: standalone DerPlayCore and SDK local dependency graph, source imports and actual receiver wiring')

pxc = (ROOT / 'App/PxcConnection.swift').read_text()
bridge = (ROOT / 'App/OpenCfMotoPxcBridge.swift').read_text()
output = (ROOT / 'App/CfmotoOutput.swift').read_text()
assert 'typealias MediaSize = ProjectionVideoFormat' in pxc
assert 'configured && !closed ? negotiated : nil' in pxc
assert 'var negotiatedCanvas: ProjectionCanvas?' in pxc and 'var negotiatedCanvas: ProjectionCanvas?' in bridge
assert 'PxcConnection.MediaSize' not in bridge
assert 'conn.negotiatedVideoFormat ?? conn.mediaSize' in output
print('PASS: native/vendor negotiated video format boundary and actual encoder wiring')

# Runtime paths transferred in the control/input/recovery slice.
assert 'private typealias SessionState = CarWithinControlSession' in receiver and 'try state.receive(data, identity:' in receiver
assert 'CarPlayInfo.HID' not in receiver and 'ProjectionInputState.dispatch(reports' in receiver
assert 'instrumentRecovery.reportStale(' in receiver and 'instrumentRecovery.observeVideo(' in receiver
for old in ('private var instrumentReconnectProbe', 'private var lastInstrumentVideoAt', 'private var instrumentVideoStale'):
    assert old not in receiver, old
assert 'private var recovery = VehicleConnectionRecovery()' in bms and 'recovery.timeout(' in bms and 'recovery.nextRetryDelay()' in bms
assert 'typealias CarPlayControl = ProjectionControlCommand' in controls
adapter = (ROOT / 'App/DerPlay/Adapters/CarWithinControlSession.swift').read_text()
assert 'ControlMessagePump' in adapter and 'extension CarPlayMediaSession: ProjectionInputEndpoint' in adapter
assert not (ROOT / 'Modules/DerPlayReceiverSupport/Sources/DerPlayReceiverSupport/InstrumentRecoveryPolicy.swift').exists()
print('PASS: live control session, input endpoint and recovery ownership wiring')
