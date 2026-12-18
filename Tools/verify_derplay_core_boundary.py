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
    assert imports <= {'Foundation', 'Network', 'Darwin'}, (source, imports)
receiver = (ROOT / 'App/NativeReceiver.swift').read_text()
runtime_source = (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/DerPlayRuntime.swift').read_text()
assert 'import DerPlayCore' in receiver and 'private let runtime: DerPlayRuntime<NWConnection' in receiver
assert 'private var generation: UUID { runtime.generation }' in receiver
assert 'runtime.startSelectedOutputs(actions: selectedActions, selected: selectedProviders)' in receiver and 'runtime.stop(cancelListener:' in receiver and 'outputs.stop()' in runtime_source
assert 'private var sessionManager: SessionManager<NWConnection, SessionState> { runtime.sessions }' in receiver and 'public let sessions: SessionManager<Connection, Session>' in runtime_source
assert 'sessionManager.admitControl(' in receiver and 'sessions.shutdown(' in runtime_source
assert 'private var connections:' not in receiver and 'private var sessions:' not in receiver
assert 'makeProjectionRouter(configuration:' in receiver and 'router.register(provider: provider)' in receiver
assert 'runtime.makeMediaRouter()' in receiver and 'guard !projectionFrames.isRetired else { return }' in receiver
assert 'projectionFrames.publish(frame)' in receiver and 'source.connect(to: media' in receiver
assert 'AudioRouter<AVAudioPCMBuffer>' in receiver
transport = (ROOT / 'Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift').read_text()
engine = (ROOT/'Engines/CarWithin/Source/CarWithinEngine.swift').read_text()
assert 'private let listener = ListenerResource<Listener>()' in runtime_source
assert 'try self.runtime.activateSource(engine, prepareOutputs:' in receiver and 'self.runtime.isSourceCurrent(engine)' in receiver
assert 'CarWithinEngine: ReceiverProjectionEngine' in engine and 'provider.start(port: configuration.port)' in engine
assert 'engine.implementation.makeSession(audioPolicy:' in receiver and 'listener?.stop()' in engine
assert 'private var airPlayIdentity' not in receiver and 'private var airPlayIdentity' in engine
assert 'self.isCurrent(), self.listener === candidate' in transport
assert 'NWListener(using:' not in receiver and 'NetService(domain:' not in receiver
assert runtime_source.index('generationLock.withLock { generationValue = UUID() }') < runtime_source.index('for route in retiredRoutes { route.markRetired() }') < runtime_source.index('for route in retiredRoutes { route.releaseOutputs() }') < runtime_source.index('listener.cancel(cancelListener)') and 'runtime.stop(cancelListener: { $0.stop() }' in receiver
primary = receiver[receiver.index('    private func configureMedia('):receiver.index('    private func configureExternalProjection(')]
secondary = receiver[receiver.index('    private func configureExternalProjection('):receiver.index('    private func handleCarWithinCommand(')]
assert primary.count('self.runtime.isCurrent(previewRun)') == 4
assert secondary.count('self.runtime.isCurrent(previewRun)') == 3
assert 'previousState?(source, active)' in secondary
assert 'guard !active, let self, self.runtime.isCurrent(previewRun)' in secondary
assert 'self.videoOutput.retireExternalPicture(sourceID: source)' in secondary
assert secondary.count('self.sessionManager.session(id: sessionID) === state, state.media === media') == 2
assert 'projectionFrames.publish(ProjectionVideoFrame(' in secondary and 'if !routesExternalSeparately { projectionFrames.publish(frame) }' in primary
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
assert 'let negotiated = conn.negotiatedVideoFormat' in output and 'let size = negotiated ?? conn.mediaSize' in output
assert 'if let negotiated { onNegotiatedCanvas?(negotiated) }' in output
print('PASS: native/vendor negotiated video format boundary and actual encoder wiring')

# Runtime paths transferred in the control/input/recovery slice.
assert 'private typealias SessionState = ReceiverControlSession' in receiver and 'try state.implementation.receive(data, identity:' in engine and 'engine.implementation.attach(connection' in receiver
assert 'CarPlayInfo.HID' not in receiver and 'ProjectionInputState.dispatch(reports' in receiver
assert 'instrumentRecovery.reportStale(' in receiver and 'instrumentRecovery.observeVideo(' in receiver
for old in ('private var instrumentReconnectProbe', 'private var lastInstrumentVideoAt', 'private var instrumentVideoStale'):
    assert old not in receiver, old
assert 'private var recovery = VehicleConnectionRecovery()' in bms and 'recovery.timeout(' in bms and 'recovery.nextRetryDelay()' in bms
assert 'typealias CarPlayControl = ProjectionControlCommand' in controls
adapter = (ROOT / 'Engines/CarWithin/Source/CarWithinControlSession.swift').read_text()
assert 'ControlMessagePump' in adapter and 'extension CarPlayMediaSession: ReceiverSecondaryDisplayMedia' in adapter
assert not (ROOT / 'Modules/DerPlayReceiverSupport/Sources/DerPlayReceiverSupport/InstrumentRecoveryPolicy.swift').exists()
print('PASS: live control session, input endpoint and recovery ownership wiring')

# Control I/O and injected product policy boundaries, not merely type declarations.
connection = (transport_package/'Sources/DerPlayCarWithinTransport/CarWithinControlConnection.swift').read_text()
assert 'CarWithinControlConnection.start(connection' in engine and 'CarWithinControlConnection.receive(connection' in engine
assert 'CarWithinControlConnection.send(wire' in engine and 'ControlConnectionIO.receive(' in connection
for old in ('connection.stateUpdateHandler =', 'connection.receive(minimumIncompleteLength:', 'connection.send(content:'):
    assert old not in receiver, old
media = (ROOT/'Engines/CarWithin/Source/CarPlayMediaSession.swift').read_text()
audio = (ROOT/'Engines/CarWithin/Source/CarPlayAudio.swift').read_text()
assert 'audioPolicy: self.makeAudioPolicy()' in receiver and 'audioPolicy: audioPolicy' in adapter
assert 'audioPolicy.route(browserAvailable:' in media and 'playbackFlow: audioPolicy.makePlaybackFlow()' in media
assert 'private var playbackFlow: any ProjectionAudioPlaybackFlow' in audio and 'playbackFlow.played(frames:' in audio
assert 'import DerPlayCore' not in media and 'import DerPlayCore' not in audio and 'import DerPlayCore' not in adapter
for old in ('private var queuedFrames', 'private var buffering', 'private var retryPlaybackAt'):
    assert old not in audio, old
discovery = (ROOT/'App/TailingDiscovery.swift').read_text()
assert 'OrderedDeviceProbe.first(' in discovery and 'DeviceDiscovery.candidates(' in discovery and 'DeviceDiscovery.isOnSameSubnet(' in discovery
assert 'DispatchGroup()' not in discovery and 'private static func number(' not in discovery
vc = (ROOT/'App/ReceiverViewController.swift').read_text()
assert 'DeviceAutoStart<AutomotiveEasyConnAdapter.NetworkKey>()' in vc and vc.count('deviceAutoStart.finish(ticket)') == 2
assert 'NetworkStartupRecovery.Wait()' in vc and 'NetworkStartupRecovery.Watch(initialAddress:' in vc
assert 'networkStartupRecovery.shouldRestart(watch:' in vc and 'networkRestartCount' not in vc
for old in ('instrumentAutoStartProbing', 'instrumentAutoStartSuppressed', 'instrumentAutoStartGeneration', 'automotiveObservedNetwork', 'automotiveSuppressedNetwork', 'automotiveSuppressUntilDisconnect'):
    assert old not in vc, old
assert 'import UIKit' not in bms and 'UIApplication' not in bms and 'VehicleDiscoveryPolicy.scansAllServices(foreground: isForeground()' in bms
host = (ROOT/'App/AppDelegate.swift').read_text()
bms_controller = (ROOT/'App/ANTBMSController.swift').read_text()
bms_provider = (ROOT/'App/DerPlay/Adapters/ReceiverBMSProvider.swift').read_text()
assert 'ReceiverAppHost.makeBMSProvider(foregroundNotification: UIApplication.willEnterForegroundNotification' in host
assert 'extension ANTBMSClient: ReceiverBMSProvider' in bms_provider and 'try registry.register(descriptor)' in bms_provider
assert 'private let bmsClient: any ReceiverBMSProvider' in bms_controller
assert 'ANTBMSClient(' not in host
assert 'ANTBMSController(client: bmsClient)' in host and 'self.bmsClient = client' in bms_controller
assert 'ANTBMSClient(' not in bms_controller and 'private let antBMS: ANTBMSController' in vc
assert 'ReceiverAppHost.makeReceiver()' in host and 'ReceiverViewController(receiver: receiver,' in host
assert 'CarWithinEngine(queue:' not in receiver and 'ReceiverConfiguration' not in engine and 'CarPlayInfo.' not in engine
start = receiver[receiver.index('func start(configuration:'):receiver.index('private func makeAudioPolicy()')]
assert start.index('guard let sourceFactory = self.sourceFactory else') < start.index('try self.runtime.activateSource(engine, prepareOutputs:') < start.index('self.startOutputs(')
# The mode availability policy moved to the real AppHost at checkpoint 117.
# Verify the UI delegates to it and the independent remote mode remains available.
app_host = (ROOT/'App/DerPlay/Adapters/ReceiverAppHost.swift').read_text()
assert 'ReceiverAppHost.supportsProjection(mode: modeControl.selectedSegmentIndex, hasLocalSource: receiver.hasProjectionSource)' in vc
assert 'case 0, 1: return hasLocalSource' in app_host and 'case 2: return true' in app_host
assert 'default: return false' in app_host
assert 'guard ticket.isValid else { return }' in transport and 'publication?.invalidate(); publication = nil' in transport
print('PASS: actual control I/O, injected audio, device discovery, auto-start and BMS lifecycle boundary wiring')

assert 'sessionManager.finishControlRead(' in receiver and 'sessionManager.finishControlTransport(' in receiver
assert 'sessionManager.isControlReceiving(' in receiver and 'sessionManager.isControlTransportCurrent(' in receiver
for old in ('private func finishReceive(', 'private func closeMediaSession(', 'sessionManager.detachTransport(', 'sessionManager.retire('):
    assert old not in receiver, old
assembly = (ROOT/'App/DerPlay/Adapters/ReceiverOutputResources.swift').read_text()
assert 'let koveVideoSource = ProjectionSourceLease()' in assembly
assert 'private var koveVideoSource: ProjectionSourceLease { runtime.outputResources.koveVideoSource }' in receiver
assert not (ROOT/'App/KoveVideoSourceLease.swift').exists()
assert 'audioPolicy.microphone(streamType:' in media and 'microphonePort: microphone.capturePort' in media
assert 'microphoneRequested: microphone.requested' in media and 'privatePlayback: microphone.privatePlayback' in media
print('PASS: actual control admission/retirement, source lease and microphone privacy policy wiring')

for filename in ('CfmotoOutput.swift', 'MotorcycleOutput.swift'):
    output_source = (ROOT/'App'/filename).read_text()
    assert 'private var inputFlow: any ProjectionOutputFlow' in output_source
    assert 'inputFlow: makeInputFlow()' in output_source and 'inputFlow.admit(isKeyFrame:' in output_source
    assert 'inputFlow.consumed()' in output_source and 'import DerPlayCore' not in output_source
    assert 'private var queued = 0' not in output_source and 'private var skipping = false' not in output_source
assert 'automotiveInputGate.admit(queued: inputFlow.queued' in output
assert 'inputFlow.recordExternalAdmission()' in output
assert 'inputFlow.resetReferenceLoss()' in (ROOT/'App/MotorcycleOutput.swift').read_text()
assert assembly.count('makeInputFlow: { VideoOutputFlow() }') == 4
assert 'CfmotoOutput(name: "voge250rr-test-pattern", makeInputFlow: { VideoOutputFlow() })' in vc
print('PASS: shared real vehicle output backlog injection; automotive-specific gate preserved')

ble_package = ROOT/'Modules/DerPlayBLETransport'
ble_manifest = json.loads(subprocess.check_output(['swift', 'package', '--package-path', str(ble_package), 'dump-package']))
assert ble_manifest['dependencies'] == []
ble = (ble_package/'Sources/DerPlayBLETransport/BLECentralTransport.swift').read_text()
assert 'CBCentralManager(delegate: self, queue: .main)' in ble and 'CBCentralManagerScanOptionAllowDuplicatesKey: true' in ble
assert 'CBCentralManager(delegate:' not in bms and 'CBCentralManagerDelegate' not in bms
assert 'transport.onDiscovery =' in bms and 'transport.onConnect =' in bms and 'transport.onDisconnect =' in bms
assert 'VehicleDiscoveryPolicy.admits(' in bms and 'VehicleDiscoveryPolicy.resolvedName(' in bms
assert 'advertisement.localName ?? ""' in bms and 'manufacturerID: advertisement.manufacturerID' in bms
assert 'relativePath = Modules/DerPlayBLETransport;' in project and 'productName = DerPlayBLETransport;' in project
print('PASS: actual BMS central transport separation and product discovery admission wiring')

peripheral = (ble_package/'Sources/DerPlayBLETransport/BLEPeripheralTransport.swift').read_text()
assert 'CBPeripheralDelegate' not in bms and 'item.delegate = self' in peripheral
assert 'gatt.attach(target)' in bms and 'gatt.detach()' in bms
assert 'gatt.pumpWrites(to: writer)' in bms and 'gatt.writeOutstanding' in bms
assert bms.index('parser.permitsRequest(frame)') < bms.index('gatt.enqueue(frame, for: writer)')
assert 'sendQueue' not in bms and 'writePending' not in bms
print('PASS: actual peripheral GATT transport and read-only request gate wiring')

media_transport = (transport_package/'Sources/DerPlayCarWithinTransport/MediaSockets.swift').read_text()
assert not (ROOT/'App/MediaSockets.swift').exists()
assert 'import DerPlayCarWithinTransport' in media and 'try makeMediaListener()' in media
assert 'ProtocolError' not in media_transport and 'CWL(' not in media_transport
assert 'pending + data.count <= 256 * 1024' in media_transport
print('PASS: concrete media TCP/UDP timing transport moved into independent package')

assert 'BackgroundKeepAlive' not in audio and 'NWConnection' not in audio and 'Darwin.bind' not in audio
assert 'MicrophoneDatagramTransport(address:' in audio and 'AudioDatagramPort(queue:' in audio
assert 'holdsBackgroundAudioSession: { BackgroundKeepAlive.holdsAudioSession || CarPlayPictureInPicture.holdsAudioSession }' in receiver
assert 'audioPolicy.holdsBackgroundAudioSession()' in media
assert 'BackgroundKeepAlive.holdsAudioSession' in (ROOT/'App/BackgroundKeepAlive.swift').read_text()
print('PASS: actual audio UDP transport and live background-audio lease injected through SDK')

server = (ROOT/'App/VideoOutputServer.swift').read_text()
assert 'VideoOutputServer(makeViewerFlow: { ViewerOutputFlow() })' in assembly
assert 'flow: makeViewerFlow()' in server and 'client.flow.admitVideo(isKeyFrame:' in server
assert 'client.flow.reserve(bytes: data.count)' in server and 'client.flow.complete(bytes: data.count)' in server
assert 'client.flow.acceptsAudio' in server and 'client.flow.resetReferenceLoss()' in server
for old in ('pendingBytes', 'skippingToIDR', 'skipPendingBytes', 'maximumPendingBytes', 'import DerPlayCore'):
    assert old not in server, old
print('PASS: real browser/raw socket byte accounting, audio admission and GOP recovery supplied via SDK')
assert 'private var channels = GATTChannelPlan<CBCharacteristic>()' in bms
assert 'channels.begin(serviceCount: services.count)' in bms and 'channels.collect(endpoints.map' in bms
assert 'channels.finishService(rankAcrossServices: selectedFamily == .ant)' in bms
assert 'channels.advance()' in bms and 'channels.reset()' in bms
assert 'channels.active?.writer' in bms and 'channels.active?.reader' in bms
assert 'selectedFamily.candidateEndpoints(' in bms and 'channels.hasNext' in bms
for old in ('private struct Link', 'private var links:', 'linkIndex', 'remainingServices'):
    assert old not in bms, old
print('PASS: live BMS service discovery and endpoint ownership in GATT transport; family ranking and read-only gate retained')

area = (ROOT/'App/DisplayViewArea.swift').read_text()
core_area = (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift').read_text()
assert 'typealias DisplayViewArea = DerPlayCore.DisplayViewArea' in area and 'struct DisplayViewArea:' not in area
assert 'public struct DisplayViewArea: Equatable' in core_area and 'public static func loadSettings(' in core_area
print('PASS: live display model alias and full historical record persistence owned by Core')
