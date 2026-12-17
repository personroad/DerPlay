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
audio_setup=part(r,'        let run = generation\n        let isCurrent = ', '        inputState.applyAppearance(to: media)')
report=part(v,'    private func report(_ message:', '    // MARK: WebSocket framing').replace('private func report','func report',1)
start=part(v,'    func start(port:', '    private var mapEnabled')
start_impl=part(v,'    private func startOnQueue(', '        if let airPlayStreamID')+'        _ = run\n    }\n'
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
struct AudioConfiguration { let browserAudio = true }
final class AudioMedia { var onBrowserAudio: ((Int,AVAudioPCMBuffer,UInt64)->Void)? }
enum CarPlayControl { case select }
enum VideoCodec { case h264 }
enum BrowserPerformance { case auto }
final class AVAudioPCMBuffer {
    let frameLength: Int
    struct Format { let channelCount: Int;let sampleRate: Double }
    let format: Format;let floatChannelData: [[Float]]?
    init(_ planes: [[Float]] = [[0.25,-0.25]], rate: Double = 48000) {
        frameLength=planes.first?.count ?? 0
        format=Format(channelCount:planes.count,sampleRate:rate)
        floatChannelData=planes
    }
}
// PACKET
final class Client {
    let wantsAudio=true,streamStarted=true
    struct Flow {let acceptsAudio=true};let flow=Flow()
}
final class VideoOutputServer {
    let queue=DispatchQueue(label:"browser.fixture")
    var performance=BrowserPerformance.auto,showTouches=false,browserAudio=false,mapEnabled=false
    var generation=UUID()
    var onLog:((String)->Void)?,onState:((String)->Void)?,onKeyframeRequest:((String)->Void)?,onStaleBrowserSource:(()->Void)?
    var onAirPlayReady:((UUID)->Void)?,onDisplay:((BrowserDisplay?,UUID?)->Void)?,onStruggling:((String,String)->Void)?
    var onTouches:((String,[TouchPoint])->Void)?,onControl:((CarPlayControl)->Void)?
    let clients=["client":Client()];var wires:[Data]=[];var stopped=0; var pictures:[Data]=[]
    func appendOnQueue(_ data:Data,codec:VideoCodec){pictures.append(data)}
    func stopOnQueue(){onTouches?("old-release",[]);browserAudio=false;generation=UUID();stopped+=1}
// TIMESTAMP
    func sendWebSocket(_ data:Data,opcode:Int,to:Client){wires.append(data)}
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
    let browser=VideoOutputServer();var presses=0,keys=0,touchEvents=0
    var videoOutput: VideoOutputServer { browser }
    func connectAudio(_ media: AudioMedia, id: UUID) {
        let configuration = AudioConfiguration()
        let delivery = runtime.sessions.deliveryLifetime(id:id)!
        // ACTUAL_AUDIO_SETUP
    }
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
            precondition(h.browser.wires[0] == Data([3,0,0,0,0,0,0,0,11,0,0,187,128,1,1,255,31,1,224]), "mono PCM wire bytes changed")
        }
        h.browser.appendAudio(AVAudioPCMBuffer([[1,-2,.nan],[2,-1,.infinity]],rate:44100),stream:100,stamp:16,isCurrent:{true})
        h.browser.queue.sync {
            precondition(h.browser.wires.last == Data([3,0,0,0,0,0,0,0,16,0,0,172,68,2,100,255,127,255,127,1,128,1,128,0,0,0,0]), "stereo PCM interleaving/clipping changed")
        }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:-1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:256,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:.nan),stream:1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:.infinity),stream:1,stamp:17,isCurrent:{true})
        h.browser.appendAudio(AVAudioPCMBuffer(rate:0),stream:1,stamp:17,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count==4) }
        print("PASS: exact mono/stereo PCM wire, clipping, nonfinite samples and malformed metadata")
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
 (p/'Test.swift').write_text(fixture.replace('// PACKET',next(line.strip().replace('private enum','enum',1) for line in v.splitlines() if 'private enum BrowserPacket:' in line)).replace('// TIMESTAMP',part(v,'    private static func appendTimestamp(', '    private func deliver(')).replace('// SERVER',start+start_impl+report+video+audio).replace('// HOST',callbacks+press+key+touch).replace('// ACTUAL_AUDIO_SETUP',audio_setup))
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
