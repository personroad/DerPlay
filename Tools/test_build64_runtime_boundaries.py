#!/usr/bin/env python3
"""Exercise the actual PXC lifecycle/route policy and guard receiver composition wiring."""
from pathlib import Path
import re, subprocess, tempfile
ROOT = Path(__file__).resolve().parents[1]
receiver = (ROOT/'App/NativeReceiver.swift').read_text()
pxc = (ROOT/'App/PxcConnection.swift').read_text()
registry = (ROOT/'Modules/DerPlayReceiverSupport/Sources/DerPlayReceiverSupport/ReceiverOutputRegistry.swift').read_text()
start = re.findall(r'providers\[\.(\w+)\] = \{', receiver)
assembly = (ROOT/'App/DerPlay/Adapters/ReceiverOutputResources.swift').read_text()
stop = re.findall(r'^\s*\.(\w+): \{ \$0\.', assembly, re.M)
assert 'OutputLifecycle(resources: self' in assembly
assert 'outputs: ReceiverOutputResources(queue: ownerQueue).makeLifecycle()' in receiver
for actual, name in [(start,'startupOrder'),(stop,'shutdownOrder')]:
    expected = re.findall(r'\.(\w+)', re.search(rf'{name}: \[Provider\] = \[(.*?)\]', registry).group(1))
    assert actual == expected, (name, actual, expected)
assert receiver.index('self.stopOnQueue()', receiver.index('func start(configuration:')) < receiver.index('self.startOutputs(')
stop_source = receiver[receiver.index('private func stopOnQueue()'):]
assert 'runtime.stop(cancelListener: { $0.stop() }' in stop_source
runtime = (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/DerPlayRuntime.swift').read_text().split('public func stop(', 1)[1]
assert runtime.index('generationLock.withLock { generationValue = UUID() }') < runtime.index('listener.cancel(') < runtime.index('resetBeforeOutputs()') < runtime.index('outputs.stop()') < runtime.index('resetAfterOutputs()') < runtime.index('sessions.shutdown(')
assert 'projectionFrames.publish(frame)' in receiver
source = (ROOT/'App/DerPlay/Adapters/CarWithinVideoSourceAdapter.swift').read_text()
assert 'presentationTimeNanoseconds: nil' in source and 'source.connect(to: media' in receiver
assert 'onAutomotiveTouches: automotiveTouchBridge' in receiver and 'onEasyConnTouches: profile.motoplayInitialCanvas == nil ? easyConnTouchBridge : nil' in receiver
assert 'self.inputState.update(source: source, points: points' in receiver
assert 'canvas?.touchPixels(x: entry.x, y: entry.y)' in (ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/RuntimePolicies.swift').read_text()
assert 'while lifecycle.releasingSockets { condition.wait() }' in pxc
assert pxc.index('sockets.forEach { $0.close() }',pxc.index('func close()')) < pxc.index('lifecycle.finishClose()')
with tempfile.TemporaryDirectory() as tmp:
    temp = Path(tmp)
    (temp/'Policy.swift').write_text('import Foundation\n'+pxc[pxc.index('struct PxcSessionLifecycle {'):])
    (temp/'Main.swift').write_text('''import Foundation
@main struct Main {
    enum Failure: Error { case first, second }
    static func main() {
        var state = PxcSessionLifecycle()
        precondition(!state.closed && !state.releasingSockets && state.failure == nil)
        precondition(state.recordFailure(Failure.first))
        precondition(!state.recordFailure(Failure.second))
        precondition(state.failure as? Failure == .first)
        precondition(state.beginClose() && state.closed && state.releasingSockets)
        precondition(!state.beginClose() && !state.recordFailure(Failure.second))
        state.finishClose()
        precondition(state.closed && !state.releasingSockets && !state.beginClose())
        var direct = PxcSessionLifecycle()
        precondition(direct.beginClose() && !direct.recordFailure(Failure.first))
        direct.finishClose()
        precondition(direct.failure == nil)
        for available in [false, true] { for request in [false, true] {
            for legacy in [false, true] { for ford in [false, true] {
                let actual = PxcSessionRoute.select(openCfMotoAvailable: available, requestsOpenCfMoto: request, legacy: legacy, fordPlain: ford)
                let expected: PxcSessionRoute = available && (request || legacy) ? .openCfMoto : (legacy ? .legacyUnavailable : (ford ? .nativeFordPlain : .nativeAuthenticated))
                precondition(actual == expected)
            }}
        }}
        print("PASS: PXC failure retention, idempotent close, teardown state and 16 engine-route combinations")
    }
}
''')
    subprocess.run(['swiftc','-swift-version','5',str(temp/'Policy.swift'),str(temp/'Main.swift'),'-o',str(temp/'test')],check=True)
    subprocess.run([str(temp/'test')],check=True)
print('PASS: actual receiver startup/stop registration, generation ordering and runtime port wiring')
