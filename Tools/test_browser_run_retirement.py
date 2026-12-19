#!/usr/bin/env python3
"""Actual browser callback installation/dispatch, video enqueue and PCM packet code, with recording endpoints.
No Network, AVFoundation, decoder or browser UI execution. Core generation is real.
"""
from pathlib import Path
import os, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
r=(root/'App/NativeReceiver.swift').read_text(); v=(root/'App/VideoOutputServer.swift').read_text()
def part(s,a,b):
    i=s.index(a); return s[i:s.index(b,i)]
callbacks=part(r,'    private func configureBrowserCallbacks(', '    /// Bind external input').replace('private func configureBrowserCallbacks','func configureBrowserCallbacks',1)
press=part(r,'    func press(_ control:', '    private func pressOnQueue(')
key=part(r,'    func requestKeyFrame(reason:', '    private func requestKeyFrameOnQueue(').replace('private func requestExternalKeyFrame(reason:', 'func requestExternalKeyFrame(reason:', 1)
output_start=part(r,'    private func startOutputs(', '    func requestHondaMirrorPage(')
assert 'let outputRun = generation' in output_start and 'requestKeyFrame(reason:' not in output_start
assert output_start.count('expectedGeneration: outputRun') >= 10
assert 'self.requestExternalKeyFrameOnQueue(reason: \"\\(instrument.displayName)回连\")' in r
assert 'self.requestExternalKeyFrameOnQueue(reason: \"KOVE450RR source recovery\")' in r
touch=part(r,'    func touches(source:', '    private func makeProjectionTouchBridge(')
video=part(v,'    func append(_ accessUnit:', '    func appendAudio(')
audio=part(v,'    func appendAudio(', '    /// Snapshot only:')
# Exercise the actual demand snapshot and quantizer as well as packet construction.
audio_demand=part(v,'    private let audioDemandLock', '    // Readiness is independent').replace('private func refreshAudioDemand','func refreshAudioDemand',1)
helper=v[v.index('enum BrowserPCM16 {'):]
audio_setup=part(r,'        let run = generation\n        let isCurrent: ', '        if configuration.audioEnabled, configuration.usesCarLinkAAC,')
report=part(v,'    private func report(_ message:', '    // MARK: WebSocket framing').replace('private func report','func report',1)
start=part(v,'    func start(port:', '    private var mapEnabled')
start_impl=part(v,'    private func startOnQueue(', '        if let airPlayStreamID')+'        refreshAudioDemand() // fixture starts with an already subscribed viewer\n        _ = run\n    }\n'
assert 'configureCallbacks(self)' in start_impl and start_impl.index('stopOnQueue()')<start_impl.index('configureCallbacks(self)')
assert 'stamp: packet.browserClockMicroseconds, isCurrent: isCurrent' in r
assert 'self.generation == run, self.hls != nil' in v
fixture=r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts
final class Resource {}
final class Source:DerPlayProvider { let descriptor=ProviderDescriptor(id:"fixture",version:"1",sdkMajor:1,capabilities:[.projectionSource]) }
struct BrowserDisplay {}
protocol ReceiverMediaSession: AnyObject { var hasEventChannel:Bool {get} }
protocol ReceiverSecondaryDisplayMedia: ReceiverMediaSession {
    var showingExternalMap:Bool {get}
    var externalMapEnabled:Bool {get}
    func requestMapKeyFrame()
}
final class Map: ReceiverSecondaryDisplayMedia {
    var hasEventChannel=false; var showingExternalMap=true; var externalMapEnabled=true; var keys=0
    func requestMapKeyFrame(){keys+=1}
}
struct AudioConfiguration {
    let audioEnabled: Bool
    let browserAudio: Bool
    let videoOutputPort: UInt16?
    var carLifeEnabled = false
    var usesCarLinkAAC = false
    struct Profile { let isExperimentalEasyConn: Bool }
    var motorcycleProfile: Profile? = nil
    init(audioEnabled: Bool = true, browserAudio: Bool = true, videoOutputPort: UInt16? = 1234) {
        self.audioEnabled = audioEnabled; self.browserAudio = browserAudio; self.videoOutputPort = videoOutputPort
    }
// EFFECTIVE_AUDIO_PROPERTY
}
final class AudioMedia { var onBrowserAudio: ((Int,AVAudioPCMBuffer,UInt64)->Void)? }
enum CarPlayControl { case select }
enum VideoCodec { case h264 }
enum BrowserPerformance { case auto }
// Own genuine, correctly typed channel pointers just as AVAudioPCMBuffer does
// (the actual AVFoundation buffer remains an Apple-only runtime concern).
final class TestPCMPlanes<T> {
    let pointer: UnsafeMutablePointer<UnsafeMutablePointer<T>>
    private let lengths: [Int]
    init(_ planes: [[T]]) {
        lengths = planes.map { $0.count }
        pointer = .allocate(capacity: max(1, planes.count))
        for (channel, values) in planes.enumerated() {
            let samples = UnsafeMutablePointer<T>.allocate(capacity: max(1, values.count))
            for (index, value) in values.enumerated() { samples.advanced(by:index).initialize(to:value) }
            pointer.advanced(by:channel).initialize(to:samples)
        }
    }
    deinit {
        for (channel,count) in lengths.enumerated() {
            _ = pointer[channel].deinitialize(count:count)
            pointer[channel].deallocate()
        }
        _ = pointer.deinitialize(count:lengths.count)
        pointer.deallocate()
    }
}
final class AVAudioPCMBuffer {
    enum CommonFormat { case pcmFormatFloat32, pcmFormatFloat64, pcmFormatInt16, pcmFormatInt32, otherFormat }
    struct Format {
        let channelCount: Int; let sampleRate: Double
        let isInterleaved: Bool; let commonFormat: CommonFormat
    }
    let frameLength: Int
    let format: Format
    let stride: Int
    private let floatPlanes: TestPCMPlanes<Float>?
    private let int16Planes: TestPCMPlanes<Int16>?
    var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { floatPlanes.map { UnsafePointer($0.pointer) } }
    var int16ChannelData: UnsafePointer<UnsafeMutablePointer<Int16>>? { int16Planes.map { UnsafePointer($0.pointer) } }
    init(_ planes: [[Float]] = [[0.25,-0.25]], rate: Double = 48000, channels: Int? = nil,
         interleaved: Bool = false, invalidStride: Int? = nil) {
        let count = channels ?? planes.count
        frameLength = (planes.first?.count ?? 0) / (interleaved ? max(1,count) : 1)
        format = Format(channelCount:count,sampleRate:rate,isInterleaved:interleaved,commonFormat:.pcmFormatFloat32)
        stride = invalidStride ?? (interleaved ? count : 1)
        floatPlanes = TestPCMPlanes(planes); int16Planes = nil
    }
    init(int16 planes: [[Int16]], rate: Double = 48000, channels: Int? = nil, interleaved: Bool = false) {
        let count = channels ?? planes.count
        frameLength = (planes.first?.count ?? 0) / (interleaved ? max(1,count) : 1)
        format = Format(channelCount:count,sampleRate:rate,isInterleaved:interleaved,commonFormat:.pcmFormatInt16)
        stride = interleaved ? count : 1
        floatPlanes = nil; int16Planes = TestPCMPlanes(planes)
    }
}
// PACKET
final class Client {
    let id = UUID()
    var wantsAudio=true
    let streamStarted=true,usesAudioClock=true
    struct Flow {let acceptsAudio=true};let flow=Flow()
}
final class VideoOutputServer {
    let queue=DispatchQueue(label:"browser.fixture")
    var performance=BrowserPerformance.auto,showTouches=false,browserAudio=false,mapEnabled=false
    var generation=UUID()
    var onLog:((String)->Void)?,onState:((String)->Void)?,onKeyframeRequest:((String)->Void)?,onStaleBrowserSource:(()->Void)?
    var onAudioSinkReadiness: (()->Void)?
    var onAirPlayReady:((UUID)->Void)?,onDisplay:((BrowserDisplay?,UUID?)->Void)?,onStruggling:((String,String)->Void)?
    var onTouches:((String,[TouchPoint])->Void)?,onControl:((CarPlayControl)->Void)?
    var clients=["client":Client()];var wireRecipients:[UUID]=[];var wires:[Data]=[];var stopped=0; var pictures:[Data]=[]
    private var lastAudioFormatByStream: [Int:String] = [:]
// AUDIO_DEMAND
    func appendOnQueue(_ data:Data,codec:VideoCodec){pictures.append(data)}
    func stopOnQueue(){onTouches?("old-release",[]);browserAudio=false;refreshAudioDemand();lastAudioFormatByStream.removeAll();generation=UUID();stopped+=1}
// TIMESTAMP
    func sendWebSocket(_ data:Data,opcode:Int,to:Client){wires.append(data);wireRecipients.append(to.id)}
// SERVER
}
final class Input:ProjectionInputEndpoint {
    var reports:[[ProjectionPixelContact]]=[]
    func sendPixelContacts(_ contacts:[ProjectionPixelContact]){reports.append(contacts)}
    func sendControl(_ command:ProjectionControlCommand){}
    func sendPlayback(_ action:ProjectionPlaybackAction){}
    func setNightMode(_ night:Bool){}
}
final class Host {
    let queue=DispatchQueue(label:"owner.fixture")
    let runtime=DerPlayRuntime<Resource,Resource,Source,String,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:[],shutdownOrder:[],shutdownActions:[:]))
    var generation:UUID{runtime.generation}
    struct State {var media:(any ReceiverMediaSession)?}
    struct Sessions {var sessionValues:[State]=[]};var sessionManager=Sessions()
    struct CarLife {
        func appendAudio(_ buffer: AVAudioPCMBuffer, stream: Int, run: UUID, isCurrent: () -> Bool) {
            preconditionFailure("Browser fixture must not send CarLife audio")
        }
    }
    struct PXC {
        func wifiAudioOutput(isCurrent: @escaping @Sendable () -> Bool) -> ((AVAudioPCMBuffer) -> Void)? {
            preconditionFailure("Browser fixture must not send PXC audio")
        }
    }
    let carLife = CarLife()
    let motorcyclePXC = PXC()
    let browser=VideoOutputServer();var presses=0,keys=0,touchEvents=0
    var videoOutput: VideoOutputServer { browser }
    func connectAudio(_ media: AudioMedia, id: UUID, configuration: AudioConfiguration = AudioConfiguration()) {
        let delivery = runtime.sessions.deliveryLifetime(id:id)!
        // ACTUAL_AUDIO_SETUP
    }
    var onAudioSinkReadiness: (()->Void)?
    var onAirPlayReady:((UUID)->Void)?,onVideoOutputState:((String)->Void)?,onBrowserDisplay:((BrowserDisplay?,UUID?)->Void)?
    var onStaleBrowserSource:(()->Void)?,onBrowserStruggling:((String,String)->Void)?
    var inputState=ProjectionInputState(contactCount:10)
    let input=Input()
    var activeInput:(any ProjectionInputEndpoint)?{input}
    func log(_ s:String){}
    func pressOnQueue(_ c:CarPlayControl){presses+=1}
    func requestKeyFrameOnQueue(reason:String){keys+=1}
    func retire(){runtime.stop(cancelListener:{_ in},resetBeforeOutputs:{},resetAfterOutputs:{inputState.resetRun()},cancelConnection:{_ in},stopSession:{_ in})}
    func start(){inputState.configure(width:800,height:480);let run=generation;browser.start(port:1234,width:800,height:480,fps:30,browserAudio:true,configureCallbacks:{[weak self] output in self?.configureBrowserCallbacks(output,run:run)})}
// HOST
}
@main struct Main {
    static func main(){
        let h=Host();var reports:[String]=[],displays=0,struggles=0,air=0,stale=0
        h.onVideoOutputState={reports.append($0)};h.onBrowserDisplay={_,_ in displays+=1};h.onBrowserStruggling={_,_ in struggles+=1};h.onAirPlayReady={_ in air+=1};h.onStaleBrowserSource={stale+=1}
        h.queue.sync{h.start()};h.browser.queue.sync{}
        let oldRun=h.generation
        // Queue old UI work while main is busy. Also queue owner-side requests
        // after retirement, by invoking saved callbacks on the owner queue itself.
        h.browser.queue.sync { h.browser.report("old");h.browser.onDisplay?(nil,nil);h.browser.onStruggling?("old","old");h.browser.onAirPlayReady?(UUID());h.browser.onStaleBrowserSource?() }
        let oldControl=h.browser.onControl!,oldKey=h.browser.onKeyframeRequest!,oldTouch=h.browser.onTouches!
        h.browser.queue.suspend()
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:1,stamp:10,isCurrent:{h.runtime.isCurrent(oldRun)})
        h.queue.sync{h.retire();h.start();oldControl(.select);oldKey("old");oldTouch("old",[TouchPoint(id:1,x:0.2,y:0.2)])}
        h.browser.queue.resume();h.browser.queue.sync{};h.queue.sync{}
        let run=h.generation
        h.browser.queue.sync{h.browser.report("new");h.browser.onDisplay?(nil,nil);h.browser.onStruggling?("new","new");h.browser.onAirPlayReady?(UUID());h.browser.onStaleBrowserSource?();h.browser.onControl?(.select);h.browser.onKeyframeRequest?("new");h.browser.onTouches?("new",[TouchPoint(id:2,x:0.5,y:0.5)])}
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:1,stamp:11,isCurrent:{h.runtime.isCurrent(run)})
        h.browser.queue.sync{};h.queue.sync{}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        // The old stale-source callback could have reached main before retirement,
        // but may not report on main once the old run has retired.
        precondition(reports==["new"] && displays==1 && struggles==1 && air==1 && stale==1)
        h.queue.sync{precondition(h.presses==1 && h.keys==1 && h.input.reports.count==1 && h.input.reports[0].filter(\.down).count==1)}
        h.browser.queue.sync{precondition(h.browser.wires.count==1 && h.browser.wires[0].first==3 && h.browser.stopped==2)}
        // Run the actual NativeReceiver audio setup and browser PCM code.
        // Legacy read EOF retains media, terminal retirement rejects packets
        // already queued as well as subsequent decoder callbacks.
        let oldMedia=AudioMedia(), newMedia=AudioMedia(), oldID=UUID(), newID=UUID()
        h.queue.sync {
            precondition(h.runtime.sessions.admit(id:oldID,connection:Resource(),session:Resource()))
            h.connectAudio(oldMedia,id:oldID)
            h.runtime.sessions.detachTransport(id:oldID)
        }
        let oldDelivery=h.queue.sync{h.runtime.sessions.deliveryLifetime(id:oldID)!}
        let oldCurrent={h.runtime.isCurrent(run) && oldDelivery.isMediaCurrent}
        h.browser.append(Data([1]),codec:.h264, isCurrent:oldCurrent)
        h.browser.queue.sync { precondition(h.browser.pictures == [Data([1])]) }
        oldMedia.onBrowserAudio?(1,AVAudioPCMBuffer(),12)
        h.browser.queue.sync { precondition(h.browser.wires.count==2) }
        h.browser.queue.suspend()
        h.browser.append(Data([2]),codec:.h264, isCurrent:oldCurrent)
        oldMedia.onBrowserAudio?(1,AVAudioPCMBuffer(),13)
        h.queue.sync {
            h.runtime.sessions.retire(id:oldID)
            precondition(h.runtime.sessions.admit(id:newID,connection:Resource(),session:Resource()))
            h.connectAudio(newMedia,id:newID)
        }
        oldMedia.onBrowserAudio?(1,AVAudioPCMBuffer(),14)
        newMedia.onBrowserAudio?(1,AVAudioPCMBuffer(),15)
        let newDelivery=h.queue.sync{h.runtime.sessions.deliveryLifetime(id:newID)!}
        h.browser.append(Data([3]),codec:.h264, isCurrent:oldCurrent)
        h.browser.append(Data([4]),codec:.h264, isCurrent:{h.runtime.isCurrent(run) && newDelivery.isMediaCurrent})
        h.browser.queue.resume()
        h.browser.queue.sync { precondition(h.browser.wires.count==3); precondition(h.browser.pictures == [Data([1]),Data([4])], "retired queued video must not reach browser") }
        h.browser.queue.sync {
            precondition(h.browser.wires[0] == Data([3,0,0,0,0,0,0,0,11,0,0,187,128,1,1,0,32,0,224]), "mono PCM wire bytes changed")
        }
        h.browser.appendAudio(AVAudioPCMBuffer([[1,-2,.nan],[2,-1,.infinity]],rate:44100),stream:100,stamp:16,isCurrent:{true})
        h.browser.queue.sync {
            precondition(h.browser.wires.last == Data([3,0,0,0,0,0,0,0,16,0,0,172,68,2,100,255,127,255,127,0,128,0,128,0,0,0,0]), "stereo PCM interleaving/clipping changed")
        }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:-1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:256,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:.nan),stream:1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:.infinity),stream:1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:0),stream:1,stamp:17,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count==4) }
        // Exact signed PCM16 bits including the negative endpoint, with both
        // planar and interleaved input, must survive browser packetization.
        let expectedPCM = Data([3,0,0,0,0,0,0,0,18,0,0,125,0,2,2,0,128,255,127,255,255,0,0])
        h.browser.appendAudio(AVAudioPCMBuffer(int16:[[.min,-1],[.max,0]],rate:32000),stream:2,stamp:18,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(int16:[[.min,.max,-1,0]],rate:32000,channels:2,interleaved:true),stream:2,stamp:18,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.suffix(2).allSatisfy { $0 == expectedPCM }) }
        h.browser.appendAudio(AVAudioPCMBuffer([[0.25,-0.25]],invalidStride:2),stream:2,stamp:18,isCurrent:{true})
        // Demand is derived from the actual browser-side subscription state.
        h.browser.queue.sync { h.browser.clients["client"]!.wantsAudio = false; h.browser.refreshAudioDemand() }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:18,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count == 6); h.browser.clients["client"]!.wantsAudio = true; h.browser.refreshAudioDemand() }
        // A queued packet from before a subscription retirement must not be
        // delivered after the same viewer opts in again, even within one media run.
        h.browser.queue.sync {
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:19,isCurrent:{true})
            h.browser.clients["client"]!.wantsAudio = false; h.browser.refreshAudioDemand()
            h.browser.clients["client"]!.wantsAudio = true; h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync { precondition(h.browser.wires.count == 6) }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:20,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count == 7) }
        print("PASS: queued PCM rejected across browser subscription retirement and re-admission")
        // Joining or re-subscribing a different viewer must not interrupt
        // a stable viewer or deliver the pre-join packet to the newcomer.
        h.browser.queue.sync {
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:20,isCurrent:{true})
            h.browser.clients["new"] = Client(); h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 8)
            precondition(h.browser.wireRecipients.last == h.browser.clients["client"]!.id)
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:21,isCurrent:{true})
            h.browser.clients["new"]!.wantsAudio = false; h.browser.refreshAudioDemand()
            h.browser.clients["new"]!.wantsAudio = true; h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 9)
            precondition(h.browser.wireRecipients.last == h.browser.clients["client"]!.id)
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:22,isCurrent:{true})
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 11)
            precondition(Set(h.browser.wireRecipients.suffix(2)) == Set(h.browser.clients.values.map(\.id)))
            h.browser.clients.removeValue(forKey:"new"); h.browser.refreshAudioDemand()
            h.browser.wires.removeLast(4); h.browser.wireRecipients.removeLast(4)
        }
        print("PASS: independent viewer join, re-subscription and stable viewer continuity")
        // A stalled network queue must neither accumulate unlimited PCM nor replay old sound.
        h.browser.queue.sync {
            for _ in 0..<100 { h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:21,isCurrent:{true}) }
        }
        h.browser.queue.sync { precondition(h.browser.wires.count == 39) }
        h.browser.queue.sync {
            for _ in 0..<32 { h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:22,isCurrent:{true}) }
            Thread.sleep(forTimeInterval:0.30)
        }
        h.browser.queue.sync { precondition(h.browser.wires.count == 39) }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:23,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count == 40) }
        print("PASS: 32-packet pending bound, 250ms expiry and reservation recovery")
        // The host must not install a browser audio callback for audio-disabled
        // or missing-output configurations, even if browserAudio preference is on.
        let disabled=AudioMedia(), noPort=AudioMedia(), optedOut=AudioMedia()
        h.queue.sync {
            h.connectAudio(disabled,id:newID,configuration:AudioConfiguration(audioEnabled:false))
            h.connectAudio(noPort,id:newID,configuration:AudioConfiguration(videoOutputPort:nil))
            h.connectAudio(optedOut,id:newID,configuration:AudioConfiguration(browserAudio:false))
            precondition(disabled.onBrowserAudio == nil && noPort.onBrowserAudio == nil && optedOut.onBrowserAudio == nil)
        }
        print("PASS: exact PCM16 bits, mono/stereo rate/layout, clipping, nonfinite samples, malformed metadata and demand admission")
        print("PASS: browser video enqueue and actual host/browser PCM callback retain legacy EOF media but suppress retired-session media queued before terminal and emitted afterward")
        let map=Map(); h.queue.sync{h.sessionManager.sessionValues=[.init(media:map)]}
        h.browser.queue.sync{h.browser.onKeyframeRequest?("map");h.browser.onTouches?("external",[TouchPoint(id:3,x:0.5,y:0.5)])}
        h.queue.sync{precondition(map.keys==1 && h.keys==1 && h.input.reports.count==1)}
        h.touches(source:"local",[TouchPoint(id:4,x:0.5,y:0.5)]);h.queue.sync{precondition(h.input.reports.count==2)}
        h.requestKeyFrame(reason:"local");h.queue.sync{precondition(map.keys==1 && h.keys==2)}
        h.requestExternalKeyFrame(reason:"instrument",expectedGeneration:run);h.queue.sync{precondition(map.keys==2 && h.keys==2)}
        h.requestExternalKeyFrame(reason:"retired instrument",expectedGeneration:oldRun);h.queue.sync{precondition(map.keys==2 && h.keys==2)}
        h.queue.sync{map.showingExternalMap=false};h.browser.queue.sync{h.browser.onKeyframeRequest?("fallback")};h.queue.sync{precondition(map.keys==2 && h.keys==3)}
        h.requestExternalKeyFrame(reason:"instrument fallback",expectedGeneration:run);h.queue.sync{precondition(map.keys==2 && h.keys==4)}
        print("PASS: secondary-map browser requests, external touch isolation, local touch and primary fallback")
        print("PASS: actual browser callback install/retirement, old release/control/keyframe/display/struggle/AirPlay/status suppressed; current callbacks and PCM packets delivered")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);ext='dylib' if sys.platform=='darwin' else 'so'
 sdk='DerPlayIntegrationContracts';core='DerPlayCore'
 for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
  sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
  subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
 config=(root/'App/ReceiverConfiguration.swift').read_text()
 effective_audio=part(config,'    var effectiveBrowserAudio:', '    var usesCarLinkAAC:')
 (p/'Test.swift').write_text(fixture.replace('// EFFECTIVE_AUDIO_PROPERTY',effective_audio).replace('// AUDIO_DEMAND',audio_demand).replace('// PACKET',next(line.strip().replace('private enum','enum',1) for line in v.splitlines() if 'private enum BrowserPacket:' in line)).replace('// TIMESTAMP',part(v,'    private static func appendTimestamp(', '    private func deliver(')).replace('// SERVER',start+start_impl+report+video+audio).replace('// HOST',callbacks+press+key+touch).replace('// ACTUAL_AUDIO_SETUP',audio_setup)+helper)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
