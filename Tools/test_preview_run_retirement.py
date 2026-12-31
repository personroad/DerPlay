#!/usr/bin/env python3
"""Run the actual main-queue preview delivery block with real Core state.
Recording display endpoint only: no VideoToolbox, actual frames, or Apple UI.
"""
from pathlib import Path
import os, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
receiver=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
start=receiver.index('            DispatchQueue.main.async { [weak self] in\n                guard let self else { return }\n                let current = self.runtime.isCurrent(previewRun)')
end=receiver.index('\n        }\n        source.connect',start)
block=receiver[start:end]
# Execute the actual source-selection/authentication prefix and registration block.
# The fixture deliberately models the synchronous non-preflight path with an Int
# configuration; real browser/CarLife/EasyConn preflight has separate fixtures.
start=receiver.index('            self.stopOnQueue()',receiver.index('    func start(configuration:'))
end=receiver.index('            let startupRun = self.generation',start)
selection=receiver[start:end]+'                let run = self.generation\n'
start=receiver.index('                let engine = sourceFactory',end)
end=receiver.index('                        self.usesKoveVideoLifecycle',start)
selection+=receiver[start:end]
fixture=r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts
final class Resource {}
final class AccessoryIdentity {}
final class SourceImplementation {
    let requiresAccessoryIdentity: Bool
    init(requiresAccessoryIdentity: Bool) { self.requiresAccessoryIdentity = requiresAccessoryIdentity }
}
final class Source: DerPlayProvider {
    let descriptor: ProviderDescriptor
    let implementation: SourceImplementation
    private(set) var stops = 0
    func stop() { stops += 1 }
    init(sdk:Int=1, requiresAccessoryIdentity: Bool = false) {
        descriptor=ProviderDescriptor(id:"fixture",version:"1",sdkMajor:sdk,capabilities:[.projectionSource])
        implementation=SourceImplementation(requiresAccessoryIdentity: requiresAccessoryIdentity)
    }
}
func CWL(_ text:String)->String{text}
final class SelectionHost {
    let queue=DispatchQueue(label:"selection.owner")
    let runtime=DerPlayRuntime<Resource,Resource,Source,String,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:["output"],shutdownOrder:[],shutdownActions:[:]))
    var generation:UUID { runtime.generation }
    var sourceFactory:((DispatchQueue,Int)->Source)?
    // This fixture models a replacement provider that owns its own auth and
    // therefore does not require the CarWithin/MFi accessory identity.
    let requiresAccessoryIdentity = false
    var failures=0, starts=0
    func stopOnQueue(){runtime.stop(cancelListener:{$0.stop()},resetBeforeOutputs:{},resetAfterOutputs:{},cancelConnection:{_ in},stopSession:{_ in})}
    func fail(_ message:String){stopOnQueue();reportFailure(message)}
    func reportFailure(_ message:String){failures+=1}
    func start(configuration:Int, identity: AccessoryIdentity? = nil) {
'''+selection+r'''
        self.runtime.startOutputs(actions:["output":{self.starts+=1}])
                    }, start: {})
                } catch {
                    engine.stop()
                    guard self.generation == run else { return }
                    self.fail("Projection source registration: \(error)")
                }
    }
}
final class Host {
    let queue=DispatchQueue(label:"preview.owner")
    let runtime=DerPlayRuntime<Resource,Resource,Source,String,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:[],shutdownOrder:[],shutdownActions:[:]))
    var previewFlow=LocalPreviewFlow(limit:4)
    var sessionID=UUID()
    func admit(){sessionID=UUID();precondition(runtime.sessions.admit(id:sessionID,connection:Resource(),session:Resource()))}
    var onVideo:((Data,Int,[Range<Int>]?) -> Void)?
    var recoveries = 0
    var diagnosticMainDelay = 0.0, diagnosticMainWork = 0.0
    var diagnosticPreviewSubmitted = 0
    func requestKeyFrameOnQueue(reason: String) { recoveries += 1 }
    struct Frame { let annexBUnitRanges: [Range<Int>]? = nil }
    func enqueue(_ number:UInt8) {
        let data=Data([number]), codec=1, previewRun=runtime.generation
        let delivery=runtime.sessions.deliveryLifetime(id:sessionID)!
        let frame = Frame()
        guard previewFlow.admit(isKeyFrame:true) == .deliver else { return }
        let mainQueuedAt = ProcessInfo.processInfo.systemUptime
'''+block+r'''
    }
    func stop(){runtime.stop(cancelListener:{_ in},resetBeforeOutputs:{},resetAfterOutputs:{previewFlow.resetRun()},cancelConnection:{_ in},stopSession:{_ in})}
}
@main struct Main {
    static func main(){
        let selection=SelectionHost()
        selection.queue.sync {
            selection.start(configuration:1)
            precondition(selection.failures==1 && selection.starts==0 && selection.runtime.sourceDescriptor==nil)
            let rejected = Source(sdk:2, requiresAccessoryIdentity: true)
            selection.sourceFactory={_,_ in rejected}
            selection.start(configuration:1)
            precondition(selection.failures==2 && selection.starts==0 && selection.runtime.sourceDescriptor==nil && rejected.stops==1)
            selection.sourceFactory={_,_ in Source()}
            selection.start(configuration:1)
            precondition(selection.failures==2 && selection.starts==1 && selection.runtime.sourceDescriptor?.id=="fixture")
            selection.stopOnQueue()
            precondition(selection.runtime.sourceDescriptor==nil)
        }
        let host=Host();var seen:[UInt8]=[]
        host.onVideo={data,_,_ in seen.append(data[0])}
        host.queue.sync {
            host.admit();host.enqueue(1);host.enqueue(2)
            host.stop();host.admit();host.enqueue(3)
            precondition(host.previewFlow.inFlight==3)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.previewFlow.inFlight==0)}
        precondition(seen == [3])
        host.queue.sync {host.enqueue(4);host.stop();host.stop()}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.previewFlow.inFlight==0)}
        precondition(seen == [3])
        host.queue.sync {
            host.admit();host.enqueue(5)
            host.runtime.sessions.detachTransport(id:host.sessionID) // legacy EOF retains media
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(seen == [3,5])
        host.queue.sync {
            host.enqueue(6);host.runtime.sessions.retire(id:host.sessionID)
            host.admit();host.enqueue(7)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.previewFlow.inFlight==0)}
        precondition(seen == [3,5,7])
        // Hold the main loop: even consecutive IDRs cannot grow the pending
        // preview queue. Recovery is emitted once, only after draining.
        host.queue.sync {
            host.stop();host.admit()
            for i in 10...39 { host.enqueue(UInt8(i)) }
            precondition(host.previewFlow.inFlight==4 && host.recoveries==0)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.previewFlow.inFlight==0 && host.recoveries==1);host.enqueue(40)}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(seen.suffix(5)==[10,11,12,13,40])
        host.queue.sync {
            for i in 50...79 {host.enqueue(UInt8(i))}
            precondition(host.previewFlow.inFlight==4)
            host.stop();host.admit() // old skipped work must not request in the replacement run
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.previewFlow.inFlight==0 && host.recoveries==1)}
        precondition(seen.last==40)
        // Completed submissions only, not attempted or retired callbacks.
        host.queue.sync {precondition(host.diagnosticPreviewSubmitted==8 && host.diagnosticMainDelay>0 && host.diagnosticMainWork>=0)}
        host.onVideo=nil
        host.queue.sync {host.enqueue(80)}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        host.queue.sync {precondition(host.diagnosticPreviewSubmitted==8 && host.previewFlow.inFlight==0)}
        print("PASS: release-visible main timing counts only eight live submitted callbacks")
        print("PASS: main-queue block bounds IDR backlog, one drain recovery, no retired-run recovery")
        print("PASS: same-run session retirement discards queued preview, legacy EOF retains media")
        print("PASS: actual source-selection branch rejects absent/incompatible source before outputs, valid source starts; real preview code suppresses retired runs and balances every admission")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);ext='dylib' if sys.platform=='darwin' else 'so'
 sdk='DerPlayIntegrationContracts';core='DerPlayCore'
 for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
  sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
  subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
 (p/'Test.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
