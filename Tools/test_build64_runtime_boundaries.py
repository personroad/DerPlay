#!/usr/bin/env python3
"""Exercise the actual PXC lifecycle/route policy and guard receiver composition wiring."""
from pathlib import Path
import re
ROOT = Path(__file__).resolve().parents[1]
receiver = (ROOT/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
pxc = (ROOT/'App/Protocols/EasyConn/PxcConnection.swift').read_text()
registry = (ROOT/'Modules/DerPlayReceiverSupport/Sources/DerPlayReceiverSupport/ReceiverOutputRegistry.swift').read_text()
start = re.findall(r'providers\[\.(\w+)\] = \{', receiver)
assembly = (ROOT/'App/DerPlay/Adapters/ReceiverOutputResources.swift').read_text()
stop = re.findall(r'^\s*\.(\w+): \{ \$0\.', assembly, re.M)
assert 'OutputLifecycle(resources: self' in assembly
assert 'outputs: ReceiverOutputResources(queue: ownerQueue).makeLifecycle()' in receiver
assert 'let selection = ReceiverOutputRegistry.Selection(' in receiver
assert 'let selectedProviders = selection.providers' in receiver
assert 'let selectedActions = providers.filter { selectedProviders.contains($0.key) }' in receiver
assert 'runtime.startSelectedOutputs(actions: selectedActions, selected: selectedProviders)' in receiver
for expression in (
    'zeeho: configuration.zeehoAddress != nil',
    'cfmoto: configuration.cfmotoProfile != nil && resolvedCFMotoTarget != nil',
    'motorcycle: configuration.motorcycleProfile != nil',
    'eylink: configuration.eylinkProfile != nil',
    'ninebot: configuration.ninebotAddress != nil',
    'declaredJPEG: configuration.declaredProtocolOutput?.engine == .declaredJPEGV1',
    'tailingSeven: configuration.tailingSevenAddress != nil',
    'tailing: configuration.tailingAddress != nil',
    'zxmoto: configuration.zxmotoAddress.map { !$0.isEmpty } ?? false',
    'carLife: configuration.carLifeEnabled',
    'carLinkDirect: configuration.carLinkHeadUnitAddress != nil',
    'carLinkRelay: configuration.carLinkRelayAddress != nil',
    'browser: configuration.videoOutputPort != nil',
):
    assert expression in receiver, expression
for actual, name in [(start,'startupOrder'),(stop,'shutdownOrder')]:
    expected = re.findall(r'\.(\w+)', re.search(rf'{name}: \[Provider\] = \[(.*?)\]', registry).group(1))
    assert actual == expected, (name, actual, expected)
assert receiver.index('self.stopOnQueue()', receiver.index('func start(configuration:')) < receiver.index('self.startOutputs(')
stop_source = receiver[receiver.index('private func stopOnQueue()'):]
assert 'runtime.stop(cancelListener: { $0.stop() }' in stop_source
runtime = (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/DerPlayRuntime.swift').read_text().split('public func stop(', 1)[1]
assert runtime.index('generationLock.withLock { generationValue = UUID() }') < runtime.index('listener.cancel(') < runtime.index('resetBeforeOutputs()') < runtime.index('outputs.stop()') < runtime.index('resetAfterOutputs()') < runtime.index('sessions.shutdown(')
assert 'projectionFrames.publish(frame)' in receiver
source = (ROOT/'App/DerPlay/Adapters/ReceiverVideoSourceAdapter.swift').read_text()
assert 'presentationTimeNanoseconds: nil' in source and 'source.connect(to: media' in receiver
assert 'onAutomotiveTouches: automotiveTouchBridge' in receiver and 'onEasyConnTouches: profile.motoplayInitialCanvas == nil ? easyConnTouchBridge : nil' in receiver
touch_delivery = receiver.split('private func deliverTouchesOnQueue(', 1)[1].split('private final class VehicleTouchBuffer', 1)[0]
assert 'self?.deliverTouchesOnQueue(source: source, points, expectedGeneration: expectedGeneration, timing: scheduledTiming)' in receiver
assert touch_delivery.index('guard expectedGeneration == nil || generation == expectedGeneration else { return }') < touch_delivery.index('inputState.update(source: source, points: points') < touch_delivery.index('ProjectionInputState.dispatch(reports, endpoint: { self.activeInput })')
assert 'canvas?.touchPixels(x: entry.x, y: entry.y)' in (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/RuntimePolicies.swift').read_text()
assert 'while lifecycle.releasingSockets { condition.wait() }' in pxc
assert pxc.index('sockets.forEach { $0.close() }',pxc.index('func close()')) < pxc.index('lifecycle.finishClose()')
pxc_policy = (ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/PxcSessionPolicies.swift').read_text()
assert 'import DerPlayAutomotiveEasyConn' in pxc
assert 'private var lifecycle = PxcSessionLifecycle()' in pxc
assert 'private let sessionRoute: PxcSessionRoute' in pxc
assert 'private var pulls = PxcPullState()' in pxc
assert 'pulls.restart()' in pxc and 'pulls.take()' in pxc and 'pulls.receive(mode: mode' in pxc
assert 'public struct PxcPullState' in pxc_policy
assert 'private var automotiveTouches = PxcTouchOwnership<TailingSocket>()' in pxc
assert 'automotiveTouches.accept(event, from: socket)' in pxc and 'automotiveTouches.release(socket)' in pxc
assert 'automotiveTouchOwner' not in pxc and 'automotiveTouchSlots' not in pxc
assert 'typealias Variant = PxcSessionVariant' in pxc and 'public enum PxcSessionVariant:' in pxc_policy
assert 'public struct PxcSessionLifecycle' in pxc_policy
assert 'public enum PxcSessionRoute: Equatable' in pxc_policy
assert 'public mutating func recordFailure' in pxc_policy
assert 'public mutating func beginClose' in pxc_policy
assert 'public mutating func finishClose' in pxc_policy
assert 'public static func select(openCfMotoAvailable:' in pxc_policy
assert 'struct PxcSessionLifecycle' not in pxc and 'enum PxcSessionRoute' not in pxc
assert 'sockets.forEach { $0.close() }' in pxc and 'lifecycle.finishClose()' in pxc
print('PASS: actual receiver startup/stop registration, generation ordering and runtime port wiring')
