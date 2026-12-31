#!/usr/bin/env python3
"""Execute real CarLife owner-queue callback installation and NativeReceiver UI bindings.
Platform socket/transport endpoints are recording fixtures, not Apple/device acceptance.
--carlife may select the original implementation for regression reproduction.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--carlife', type=Path, default=root/'App/Protocols/CarLife/CarLifeOutput.swift')
p.add_argument('--only-carlife', action='store_true')
a = p.parse_args()
car = a.carlife.read_text()
receiver = (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()

def part(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]

new_api = '    struct Callbacks {' in car
fields = part(car, '    struct Callbacks {' if new_api else '    var onLog:', '    func start(')
if not new_api:
    # Only a fixture compatibility entry for the old caller-side property API.
    fields += '''
    struct Callbacks {
        var onLog: ((String)->Void)? = nil
        var onState: ((String)->Void)? = nil
        var onTouches: (([TouchPoint])->Void)? = nil
        var onControl: ((CarPlayControl)->Void)? = nil
        var onKeyframeRequest: ((String)->Void)? = nil
    }
    func start(targetAddress: String?, width: Int, height: Int, fps: Int, callbacks: Callbacks) {
        onLog=callbacks.onLog; onState=callbacks.onState; onTouches=callbacks.onTouches
        onControl=callbacks.onControl; onKeyframeRequest=callbacks.onKeyframeRequest
        start(targetAddress:targetAddress,width:width,height:height,fps:fps)
    }
'''
readiness = part(car, '    private let readinessLock', '    // A callback bundle') if 'private let readinessLock' in car else ''
video_type = '    private struct QueuedVideo {'
has_video_ingress = video_type in car
start = part(car, '    func start(', video_type if has_video_ingress else '    func append(')
video_ingress = ''
if has_video_ingress:
    video_ingress = part(car, '    private let videoIngressLock', '    private let readinessLock')
    video_ingress += part(car, video_type, '    func append(')
audio_diagnostics = part(car, 'private final class CarLifeAudioDiagnostics', '// MARK: - Transport link')
audio_queue = part(car, 'private final class CarLifePCMQueue<Packet>', '/// Counts source frames') if 'private final class CarLifePCMQueue<Packet>' in car else ''
audio_clear = part(car, '    private func resetAudioQueues()', '    private func stopOnQueue()') if 'private func clearAudio(' in car else ''
stop = part(car, '    func stop()', '    // MARK: Listeners')
make_session = part(car, '    private func makeSession(', '    private func receive(')
lifecycle = part(car, '    private func stopOnQueue()', '    deinit {')
car_fixture = r'''
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
import DerPlayIntegrationContracts
import DerPlayCore
typealias CarPlayControl = ProjectionControlCommand
func CWL(_ text: String, _ args: [String] = []) -> String { text }
final class FixtureListener { func cancel() {} }
struct VideoParameterSets { enum Codec { case h264 }; init(codec: Codec) {} }
typealias VideoCodec = VideoParameterSets.Codec
final class Session {
    let id = UUID()
    var log: ((String)->Void)?, onState: ((String)->Void)?
    // SESSION_TOUCH_API
    var videoDiagnostics: ProjectionVideoDiagnostics?
    var onControl: ((CarPlayControl)->Void)?, onKeyframeRequest: ((String)->Void)?
    var active = true
    var declaredAudioChannels: [Int: Int] { [:] }
    var onH264Request: (() -> Void)?
    var onAACCapability: ((Bool?) -> Void)?
    var onVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)?
    var prepareInitialVideo: ((ProjectionVideoFormat) -> ProjectionVideoFormat?)?
    var onInitialVideoCommitted: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)?
    var reportedVoiceInputUnavailable: Bool?
    var reportedBluetoothAudio: Bool?
    var allowsCarMic: Bool { reportedVoiceInputUnavailable != true }
    var authenticated = false
    var projectionReady = false
    var programAudioReady = false
    var voiceReady = false
    var callPlaybackReady = false
    func audioLinkID(channel: Int) -> UUID? { nil }
    init(peer: String, width: Int, height: Int, maxFPS: Int) {}
    func tick() {}
    func close(reason: String) { // SESSION_RELEASE
        active = false
        onState?(reason)
    }
}
// DIAGNOSTICS
final class CarLifeOutput {
    private let audioDiagnostics = CarLifeAudioDiagnostics()
    private let videoDiagnostics = ProjectionVideoDiagnostics()
    // VIDEO_INGRESS
    static let ports: [UInt16] = [7240]
    private let queue=DispatchQueue(label:"actual-carlife-lifecycle")
    private var generation=UUID(), running=false, targetAddress:String?
    private var videoWidth=1280, videoHeight=720, maxFPS=30
    private var listeners:[FixtureListener]=[], session:Session?
    private var timer:DispatchSourceTimer?
    private var parameters=VideoParameterSets(codec:.h264), warnedCodec=false
    private var discoverySocket:Int32 = -1, querySocket:Int32 = -1
    private var queryReplies=0, discoveryErrorLogged=false
    private var discoveryInterfaceLogged=false, discoverySendReportLogged=false
    private func listenForDiscoveryQueries() {}
    private func listen(port:UInt16,channel:Int,run:UUID) {}
    private func receiveDiscoveryQueries() {}
    private func checkSession() {}
    private func discover() {}
    private func resetAudioQueues() {}
    func flush(){queue.sync{}}
    func suspend(){queue.suspend()}
    func resume(){queue.resume()}
    func installSession(){queue.sync{session=makeSession(peer:"fixture")}}
    func enqueueOldEvent(){queue.async{self.session?.onControl?(.home);self.session?.onState?("old event")}}
    func emitNewEvent(){queue.sync{session?.onControl?(.select);session?.onState?("new event")}}
// ACTUAL
}
func runCarLifeFixture() {
    let output=CarLifeOutput()
    var oldControls:[CarPlayControl]=[], newControls:[CarPlayControl]=[], oldStates:[String]=[], newStates:[String]=[]
    var oldReleases=0,newReleases=0
    let old=CarLifeOutput.Callbacks(onState:{oldStates.append($0)},onTouches:{if $0.isEmpty{oldReleases+=1}},onControl:{oldControls.append($0)})
    let new=CarLifeOutput.Callbacks(onState:{newStates.append($0)},onTouches:{if $0.isEmpty{newReleases+=1}},onControl:{newControls.append($0)})
    output.start(targetAddress:nil,width:800,height:480,fps:30,callbacks:old)
    output.flush(); output.installSession()
    RunLoop.main.run(until:Date().addingTimeInterval(0.03))
    oldStates.removeAll()
    // Old worker is deliberately suspended while the next run is requested.
    // Caller-side rebinding would direct the old input and stop release to new.
    output.suspend(); output.enqueueOldEvent(); output.stop()
    output.start(targetAddress:nil,width:800,height:480,fps:30,callbacks:new)
    output.resume(); output.flush(); output.installSession(); output.emitNewEvent()
    RunLoop.main.run(until:Date().addingTimeInterval(0.03))
    precondition(oldControls == [.home] && newControls == [.select], "old input rebound to the new callback bundle")
    precondition(oldReleases == 1 && newReleases == 0, "old release rebound to new output")
    precondition(oldStates.contains("old event") && !newStates.contains("old event") && newStates.contains("new event"), "queued UI message rebound after restart")
    output.stop(); output.flush(); RunLoop.main.run(until:Date().addingTimeInterval(0.03))
    precondition(newReleases == 1)
    print("PASS: actual CarLife callback installation/stop order and queued state snapshot; old release and input retain old callback identity")
}
'''.replace('// DIAGNOSTICS',audio_diagnostics).replace('// VIDEO_INGRESS', video_ingress).replace('// ACTUAL',readiness+fields+start+stop+make_session+lifecycle)

if 'CarLifeCodecEvidence.systemAudioReport' in readiness:
    car_fixture += '\nstruct CarLifeCodecEvidence {\n' + part(car, '    static func systemAudioReport(', '    static func aacSupport(') + '}\n'

if audio_clear:
    car_fixture = audio_queue + '\n' + car_fixture
    car_fixture = car_fixture.replace('    private func resetAudioQueues() {}', '''    private struct QueuedAudio { let frames: Int; let stream: Int; let run: UUID }
    private let mediaQueue = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
    private let navigationQueue = CarLifePCMQueue<QueuedAudio>(limit: 450_000_000)
''' + audio_clear)

if 'var onTimedTouches:' in car:
    car_fixture = car_fixture.replace('// SESSION_TOUCH_API',
        'var onTouches: (([TouchPoint], ProjectionTouchCapture)->Void)?')
    car_fixture = car_fixture.replace('// SESSION_RELEASE', 'onTouches?([], ProjectionTouchCapture(isSynthetic: true))')
else:
    car_fixture = car_fixture.replace('// SESSION_TOUCH_API', 'var onTouches: (([TouchPoint])->Void)?')
    car_fixture = car_fixture.replace('// SESSION_RELEASE', 'onTouches?([])')

host_fixture = ''
if not a.only_carlife:
    helpers = part(receiver, '    private func makeOutputStateCallback', '    /// Installed on the browser server')
    block = receiver.split('        providers[.carLinkDirect] = {',1)[1].split('        providers[.',1)[0]
    pairing = part(block, '                self.carLinkDirect.onState =', '                let input =')
    assert 'retireCarLinkPairing(run: retiringRun)' in receiver and 'let retiringRun = generation' in receiver
    carlife_start = part(receiver, '    private func startCarLifeOutput(', '    private func makeAudioPolicy(')
    assert 'onState: makeOutputStateCallback(run: run) { $0.onCarLifeState?($1) }' in carlife_start
    assert 'readinessRun: run' in carlife_start
    assert 'self.startCarLifeOutput(configuration: configuration, run: outputRun)' in receiver
    assert 'startExternalAudioPreflight' not in receiver
    host_fixture = r'''
final class Resource {}
final class Source: DerPlayProvider {
    let descriptor=ProviderDescriptor(id:"fixture",version:"1",sdkMajor:1,capabilities:[.projectionSource])
}
final class CarLinkDirect {
    enum PairingRequest { case pin, replace }
    var onState:((String)->Void)?,onPairing:((PairingRequest,UUID)->Void)?,onPairingEnded:(()->Void)?
}
final class NativeReceiver {
    let queue=DispatchQueue(label:"receiver-fixture")
    let runtime=DerPlayRuntime<Resource,Resource,Source,Int,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:[],shutdownOrder:[],shutdownActions:[:]))
    let carLinkDirect=CarLinkDirect()
    private var carLinkPairingRun:UUID?
    var onCarLinkState:((String)->Void)?,onCarLinkPairing:((CarLinkDirect.PairingRequest,UUID)->Void)?,onCarLinkPairingEnded:(()->Void)?
    func log(_ message:String){}
    func bind(outputRun:UUID){ // ACTUAL_PAIRING
    }
    // ACTUAL_HELPERS
    func callback()->(String)->Void { makeOutputStateCallback(run:runtime.generation){ $0.onCarLinkState?($1) } }
    func retire(){let retiringRun=runtime.generation;runtime.stop(cancelListener:{_ in},resetBeforeOutputs:{self.retireCarLinkPairing(run:retiringRun)},resetAfterOutputs:{},cancelConnection:{_ in},stopSession:{_ in})}
}
func runHostFixture(){
    let h=NativeReceiver(); var states:[String]=[], presented:[UUID]=[], ended=0
    h.onCarLinkState={states.append($0)};h.onCarLinkPairing={_,id in presented.append(id)};h.onCarLinkPairingEnded={ended+=1}
    let oldID=UUID(),newID=UUID()
    h.queue.sync {h.bind(outputRun:h.runtime.generation);h.carLinkDirect.onPairing?(.pin,oldID)}
    RunLoop.main.run(until:Date().addingTimeInterval(0.03));precondition(presented == [oldID])
    // DispatchQueue.sync from the main thread may execute on that thread.
    // Use a real worker and hold main delivery until retirement has completed.
    let workerFinished=DispatchSemaphore(value:0)
    h.queue.async {
        defer { workerFinished.signal() }
        let oldStatus=h.callback(),oldEnd=h.carLinkDirect.onPairingEnded!,oldDirect=h.carLinkDirect.onState!
        oldStatus("old status");oldDirect("old direct")
        h.retire();h.bind(outputRun:h.runtime.generation)
        h.callback()("new status");h.carLinkDirect.onState?("new direct")
        h.carLinkDirect.onPairing?(.pin,newID)
        oldEnd() // Arrives after the new alert is scheduled.
    }
    workerFinished.wait()
    RunLoop.main.run(until:Date().addingTimeInterval(0.03))
    precondition(states == ["new status","new direct"],"retired output status delivered")
    precondition(presented == [oldID,newID] && ended == 1,"old cleanup dismissed new pairing")
    h.queue.sync{h.carLinkDirect.onPairingEnded?();h.carLinkDirect.onPairingEnded?()}
    RunLoop.main.run(until:Date().addingTimeInterval(0.03));precondition(ended==2,"pairing cleanup must be idempotent")
    print("PASS: actual NativeReceiver output state and CarLink pairing bindings reject late callbacks and retire only the owning alert")
}
'''.replace('// ACTUAL_PAIRING', pairing).replace('// ACTUAL_HELPERS',helpers)

with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp); ext='dylib' if sys.platform=='darwin' else 'so'
    for name,deps in [('DerPlayIntegrationContracts',[]),('DerPlayCore',['-I',tmp,'-L',tmp,'-lDerPlayIntegrationContracts'])]:
        sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
        subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(path/(name+'.swiftmodule')),'-o',str(path/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
    code=car_fixture+host_fixture+'\n@main struct Main { static func main() { runCarLifeFixture(); '+('' if a.only_carlife else 'runHostFixture()')+' } }\n'
    (path/'Test.swift').write_text(code)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-lDerPlayCore','-lDerPlayIntegrationContracts',str(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(path/'Test.swift'),'-o',str(path/'test')],check=True)
    subprocess.run([str(path/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
