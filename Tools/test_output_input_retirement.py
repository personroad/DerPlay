#!/usr/bin/env python3
"""Actual host input callback bindings and Core input delivery, with recording endpoint.
No Apple UI/transport acceptance. --receiver permits testing a pre-fix source file.
"""
from pathlib import Path
import argparse, os, re, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser()
p.add_argument('--receiver', type=Path, default=root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
p.add_argument('--static-only', action='store_true')
args = p.parse_args()
receiver = args.receiver.read_text()

def section(start, end):
    return receiver[receiver.index(start):receiver.index(end, receiver.index(start))]

factory = (section('    private func makeOutputInputCallbacks(', '    private func startOutputs(')
           if 'private func makeOutputInputCallbacks(' in receiver else '')
touches = section('    func touches(source:', '    private func makeProjectionTouchBridge(')
bridge = section('    private func makeProjectionTouchBridge(', '    private var zeehoConfirmHeld')
press = section('    func press(_ control:', '    /// Day/night appearance')
# Compile the real provider bindings, not a copy of the desired generation guard.
bindings = []
for obj, provider in [('carLife','carLife'), ('carLinkDirect','carLinkDirect'), ('carLink','carLinkRelay')]:
    block = receiver.split(f'        providers[.{provider}] = {{',1)[1].split('        providers[.',1)[0]
    selected = [line.strip() for line in block.splitlines() if 'let input = self.makeOutputInputCallbacks' in line or f'self.{obj}.onTouches =' in line or f'self.{obj}.onControl =' in line]
    if obj == 'carLife' and 'startCarLifeOutput(configuration:' in block:
        helper = section('    private func startCarLifeOutput(', '    private func makeAudioPolicy()')
        bindings.append(helper)
        selected = ['startCarLifeOutput(configuration: configuration, run: outputRun)']
    elif obj == 'carLife' and 'callbacks: .init(' in block:
        call = block[block.index('self.carLife.start('):block.index('\n            }')]
        selected.append(call)
    else:
        assert len(selected) in (2,3), (obj,selected)
    bindings.append(f'    func bind{obj}(outputRun: UUID) {{\n'+'\n'.join(selected)+'\n    }')
if factory:
    assert 'onControl: self.makeOutputInputCallbacks(source: "kove24", run: outputRun).control' in receiver
    assert re.search(r'requestNavigation: \{ \[weak self\].*?runtime\.isCurrent\(outputRun\).*?requestNinebotNavigation\?\(\)',receiver,re.S)
if args.static_only:
    assert 'source == "carlife" || source == "easyconn-pxc"' in bridge
    assert 'uniqueIDs == buffer.contactIDs' in touches and 'uniqueIDs.count != points.count' in touches and 'if let lastMove' in touches
    assert touches.index('let uniqueIDs = Set(points.lazy.map') < touches.index('buffer.lock.withLock')
    assert 'expectedGeneration == nil || generation == expectedGeneration' in touches
    assert 'latest.timing?.coalesced = previous.coalesced + 1' in touches
    assert 'self.touchDiagnostics.drain().forEach(self.log)' in touches
    assert 'onTimedTouches: makeTimedProjectionTouchBridge' in receiver
    print('PASS: CarLife/EasyConn motion-only coalescing, gesture edges and run isolation (source)')
    raise SystemExit(0)

fixture = r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts
typealias CarPlayControl = ProjectionControlCommand
extension ProjectionControlCommand { var title: String { rawValue } }
func CWL(_ text: String, _ args: [String]) -> String { text }
protocol ReceiverSecondaryDisplayMedia { var externalMapEnabled: Bool { get } }
protocol ReceiverMediaSession: ProjectionInputEndpoint { var hasEventChannel: Bool { get } }
final class Recorder: ProjectionInputEndpoint {
    var controls: [ProjectionControlCommand] = []
    var reports: [[ProjectionPixelContact]] = []
    func sendPixelContacts(_ contacts: [ProjectionPixelContact]) { reports.append(contacts) }
    func sendControl(_ command: ProjectionControlCommand) { controls.append(command) }
    func sendPlayback(_ action: ProjectionPlaybackAction) {}
    func setNightMode(_ night: Bool) {}
}
final class Connection {}
final class Session { let media: ProjectionInputEndpoint?; init(_ media: ProjectionInputEndpoint) { self.media = media } }
final class Listener: DerPlayProvider {
    let descriptor = ProviderDescriptor(id:"fixture",version:"1",sdkMajor:1,capabilities:[.projectionSource])
    func stop() {}
}
final class Resource {}
struct ReceiverConfiguration { let carLifeAddress: String? = nil; let width=800, height=480, maxFPS=30 }
final class Output {
    struct Callbacks {
        var onLog: ((String)->Void)?; var onState: ((String)->Void)?
        var onTouches: (([TouchPoint])->Void)?; var onControl: ((CarPlayControl)->Void)?
        var onKeyframeRequest: ((String)->Void)?
        var onH264Request: ((Bool, @escaping () -> Bool) -> Void)? = nil
        var onVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat, @escaping () -> Bool) -> Void)? = nil
        var onProjectionReadiness: (() -> Void)? = nil
        var onTimedTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)? = nil
        var prepareInitialVideo: ((ProjectionVideoFormat) -> ProjectionVideoFormat)? = nil
        var onInitialVideoCommitted: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)? = nil
    }
    func start(targetAddress: String?, width: Int, height: Int, fps: Int, readinessRun: UUID? = nil, callbacks: Callbacks) {
        if let timed = callbacks.onTimedTouches {
            onTouches = { timed($0, ProjectionTouchCapture()) }
        } else {
            onTouches = callbacks.onTouches
        }
        onControl=callbacks.onControl
    }
    var onTouches: (([TouchPoint]) -> Void)?
    var onControl: ((CarPlayControl) -> Void)?
}
final class Host {
    let queue = DispatchQueue(label:"output-input-fixture")
    let runtime = DerPlayRuntime<Connection,Session,Listener,Int,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:[],shutdownOrder:[],shutdownActions:[:]))
    var generation: UUID { runtime.generation }
    var sessionManager: SessionManager<Connection,Session> { runtime.sessions }
    var activeInput: ProjectionInputEndpoint? { sessionManager.sessionValues.first?.media }
    var inputState = ProjectionInputState(contactCount: 5)
    var touchDiagnostics = ProjectionTouchDiagnostics()
    let carLife = Output(), carLinkDirect = Output(), carLink = Output()
    let configuration = ReceiverConfiguration()
    var onCarLifeState: ((String)->Void)?
    var onCarLifeH264Request: ((Bool)->Void)?
    var onCarLifeVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat)->Void)?
    func makeOutputStateCallback<Value>(run: UUID, deliver: @escaping (Host, Value)->Void) -> (Value)->Void { { _ in } }
    func requestExternalKeyFrame(reason: String, expectedGeneration: UUID) {}
    func log(_ message: String) {}
    func admit(_ recorder: Recorder) {
        inputState.configure(width:800,height:480)
        precondition(sessionManager.admit(id:UUID(),connection:Connection(),session:Session(recorder)))
    }
    func stop() { runtime.stop(cancelListener:{_ in},resetBeforeOutputs:{self.inputState.resetRun()},resetAfterOutputs:{ _ = self.touchDiagnostics.drain() },cancelConnection:{_ in},stopSession:{_ in}) }
'''+factory+touches+bridge+press+'\n'.join(bindings)+r'''
    func exercise(_ name: String, output: Output, bind: (UUID)->Void) {
        let old = Recorder(), fresh = Recorder()
        queue.sync {
            admit(old); bind(generation)
            let oldTouch=output.onTouches!, oldControl=output.onControl!
            // These callbacks enqueue before retirement but execute only after the new run starts.
            oldTouch([TouchPoint(id:1,x:0.1,y:0.1)]); oldControl(.home)
            stop(); admit(fresh); bind(generation)
            output.onTouches!([TouchPoint(id:2,x:0.75,y:0.5)]); output.onControl!(.select)
            // A late old release must not erase the new run's active contact.
            oldTouch([]); oldControl(.back)
        }
        queue.sync {
            precondition(old.controls.isEmpty && old.reports.isEmpty)
            precondition(fresh.controls == [.select], "\(name) stale control: \(fresh.controls)")
            precondition(fresh.reports.count == 1 && fresh.reports[0].contains(where:{$0.down && $0.x > 500}), "\(name) stale touch/release")
        }
        // Verify the live multi-contact snapshot route and release, including a
        // negative legacy ID which must take the pre-existing fallback path.
        output.onTouches!([TouchPoint(id:2,x:0.7,y:0.5),TouchPoint(id:3,x:0.2,y:0.3)])
        queue.sync { precondition(fresh.reports.last!.filter(\.down).count == 2) }
        output.onTouches!([TouchPoint(id:3,x:0.3,y:0.4)])
        queue.sync { precondition(fresh.reports.last!.contains { !$0.down } && fresh.reports.last!.filter(\.down).count == 1) }
        output.onTouches!([TouchPoint(id:-1,x:0.5,y:0.5)])
        queue.sync { precondition(fresh.reports.last!.filter(\.down).count == 1) }
        output.onTouches!([])
        queue.sync { precondition(fresh.reports.last!.allSatisfy { !$0.down }); stop() }
        print("PASS actual \(name) input bindings reject retired callbacks at delivery")
    }
    func exerciseVehicleReorderedMoves() {
        for source in ["carlife", "easyconn-pxc"] {
            let receiver = Recorder()
            queue.sync {
                admit(receiver)
                let touch = makeProjectionTouchBridge(source: source, generation: generation)
                // Initial two-finger down, then the provider changes array order
                // while both fingers remain held. Several moves arrive before
                // the receiver queue drains; only the latest position is needed.
                touch([TouchPoint(id: 11, x: 0.1, y: 0.2), TouchPoint(id: 22, x: 0.8, y: 0.7)])
                touch([TouchPoint(id: 22, x: 0.7, y: 0.6), TouchPoint(id: 11, x: 0.2, y: 0.3)])
                for i in 0..<1000 {
                    let a = TouchPoint(id: 11, x: 0.4, y: 0.5)
                    let b = TouchPoint(id: 22, x: 0.6, y: 0.4)
                    touch(i % 2 == 0 ? [a, b] : [b, a])
                }
                touch([])
            }
            queue.sync {
                let reports = receiver.reports
                precondition(reports.count == 3, "reordered move should coalesce to down, final move, up for \(source): \(reports.count)")
                precondition(reports[0].filter(\.down).count == 2, "initial two-finger down lost")
                precondition(reports[1].filter(\.down).count == 2, "reordered move lost active fingers")
                precondition(reports[1].contains { $0.down && $0.x > 450 && $0.y > 150 }, "latest moved coordinate missing")
                precondition(reports[2].filter { !$0.down }.count == 2, "both fingers must release")
                stop()
            }
        }
        print("PASS vehicle coalescing treats contact array reordering as movement and preserves both releases")
    }
    func exerciseVehicleMalformedDuplicatePreservesContactSet() {
        for source in ["carlife", "easyconn-pxc"] {
            let receiver = Recorder()
            queue.sync {
                admit(receiver)
                let touch = makeProjectionTouchBridge(source: source, generation: generation)
                touch([TouchPoint(id: 31, x: 0.1, y: 0.2)])
                touch([TouchPoint(id: 31, x: 0.2, y: 0.3)])
                // Duplicate IDs are invalid as a complete snapshot. The host
                // must reject it without replacing the last valid contact set.
                touch([TouchPoint(id: 31, x: 0.8, y: 0.8), TouchPoint(id: 31, x: 0.9, y: 0.9)])
                touch([TouchPoint(id: 31, x: 0.6, y: 0.7)])
                touch([])
            }
            queue.sync {
                let reports = receiver.reports
                precondition(reports.count == 4, "malformed duplicate must not poison contact tracking for \(source): \(reports.count)")
                precondition(reports[0].contains { $0.down && $0.x < 100 }, "initial down lost")
                precondition(reports[1].contains { $0.down && $0.x > 100 && $0.x < 250 }, "pre-invalid move must flush before malformed batch")
                precondition(reports[2].contains { $0.down && $0.x > 350 }, "post-invalid valid move must still reach HID")
                precondition(reports[3].contains { !$0.down }, "final release lost")
                stop()
            }
        }
        print("PASS malformed duplicate vehicle snapshot does not replace the accepted contact set")
    }
    func exerciseLocalTouches() {
        let receiver = Recorder()
        queue.sync { admit(receiver) }
        touches(source: "local", [TouchPoint(id:1,x:0.5,y:0.5)])
        touches(source: "local", [])
        queue.sync {
            precondition(receiver.reports.count == 2)
            precondition(receiver.reports[0].contains { $0.down })
            precondition(receiver.reports[1].allSatisfy { !$0.down })
            let line = touchDiagnostics.drain().first ?? ""
            precondition(line.contains("DerPlay touch local snapshots=2"), line)
            precondition(line.contains("hidCalls=2"), line)
            stop()
        }
        print("PASS local touch down/up diagnostics preserve HID reports")
    }
    func exerciseVehicleMoves() {
        for source in ["carlife", "easyconn-pxc"] {
            let receiver = Recorder()
            queue.sync {
                admit(receiver)
                let touch = makeProjectionTouchBridge(source: source, generation: generation)
                for x in [0.1, 0.3, 0.5, 0.7] {
                    touch([TouchPoint(id: 8, x: x, y: 0.5)])
                }
                touch([])
            }
            queue.sync {
                let reports = receiver.reports
                precondition(reports.count == 3, "expected down, final move, up for \(source)")
                precondition(reports[0].contains { $0.down && $0.x < 100 })
                precondition(reports[1].contains { $0.down && $0.x > 500 })
                precondition(reports[2].contains { !$0.down && $0.x > 500 })
                let line = touchDiagnostics.drain().first ?? ""
                precondition(line.contains("snapshots=5 syntheticReleases=0 coalescedMoves=2 hidCalls=3"), line)
                precondition(line.contains("receiveToHIDCallMaxMs="), line)
                stop()
            }
        }
        print("PASS vehicle touches coalesce moves without losing their final coordinate or release")
    }
}
@main struct Main { static func main() {
    let host=Host()
    host.exercise("CarLife",output:host.carLife,bind:host.bindcarLife)
    host.exercise("CarLink direct",output:host.carLinkDirect,bind:host.bindcarLinkDirect)
    host.exercise("CarLink relay",output:host.carLink,bind:host.bindcarLink)
    host.exerciseVehicleMoves()
    host.exerciseVehicleReorderedMoves()
    host.exerciseVehicleMalformedDuplicatePreservesContactSet()
    host.exerciseLocalTouches()
} }
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); ext='dylib' if sys.platform=='darwin' else 'so'
    sdk='DerPlayIntegrationContracts'; core='DerPlayCore'
    for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
        sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
        subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
    (p/'Test.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(p/'Test.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
