#!/usr/bin/env python3
"""Actual host input callback bindings and Core input delivery, with recording endpoint.
No Apple UI/transport acceptance. --receiver permits testing a pre-fix source file.
"""
from pathlib import Path
import argparse, os, re, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser()
p.add_argument('--receiver', type=Path, default=root/'App/NativeReceiver.swift')
receiver = p.parse_args().receiver.read_text()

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

fixture = r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts
typealias CarPlayControl = ProjectionControlCommand
extension ProjectionControlCommand { var title: String { rawValue } }
func CWL(_ text: String, _ args: [String]) -> String { text }
protocol ReceiverSecondaryDisplayMedia { var externalMapEnabled: Bool { get } }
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
        var onProjectionReadiness: (() -> Void)? = nil
    }
    func start(targetAddress: String?, width: Int, height: Int, fps: Int, readinessRun: UUID? = nil, callbacks: Callbacks) {
        onTouches=callbacks.onTouches; onControl=callbacks.onControl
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
    let carLife = Output(), carLinkDirect = Output(), carLink = Output()
    let configuration = ReceiverConfiguration()
    var onCarLifeState: ((String)->Void)?
    func makeOutputStateCallback<Value>(run: UUID, deliver: @escaping (Host, Value)->Void) -> (Value)->Void { { _ in } }
    func requestExternalKeyFrame(reason: String, expectedGeneration: UUID) {}
    func log(_ message: String) {}
    func admit(_ recorder: Recorder) {
        inputState.configure(width:800,height:480)
        precondition(sessionManager.admit(id:UUID(),connection:Connection(),session:Session(recorder)))
    }
    func stop() { runtime.stop(cancelListener:{_ in},resetBeforeOutputs:{self.inputState.resetRun()},resetAfterOutputs:{},cancelConnection:{_ in},stopSession:{_ in}) }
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
}
@main struct Main { static func main() {
    let host=Host()
    host.exercise("CarLife",output:host.carLife,bind:host.bindcarLife)
    host.exercise("CarLink direct",output:host.carLinkDirect,bind:host.bindcarLinkDirect)
    host.exercise("CarLink relay",output:host.carLink,bind:host.bindcarLink)
} }
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); ext='dylib' if sys.platform=='darwin' else 'so'
    sdk='DerPlayIntegrationContracts'; core='DerPlayCore'
    for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
        sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
        subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
    (p/'Test.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(p/'Test.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
