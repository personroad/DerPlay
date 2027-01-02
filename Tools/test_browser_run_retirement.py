#!/usr/bin/env python3
"""Actual browser callback installation/dispatch, video enqueue and PCM packet code, with recording endpoints.
No Network, AVFoundation, decoder or browser UI execution. Core generation is real.
"""
from pathlib import Path
import os, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
r=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text(); v=(root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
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
mic=part(v,'    // All microphone session state','    private let queue') + part(v,'    /// The UUID binds PCM','    // MARK: WebSocket input').replace('private func receiveCallMicrophone','func receiveCallMicrophone',1)
# Exercise the actual demand snapshot and quantizer as well as packet construction.
audio_demand=part(v,'    private let audioDemandLock', '    // Readiness is independent').replace('private func refreshAudioDemand','func refreshAudioDemand',1)
helper=v[v.index('enum BrowserPCM16 {'):]
# Capture the decoded PCM routing the fixture exercises. The EasyConn call sink
# belongs to the separate vehicle voice setup outside this fixture.
audio_setup = part(r, '        let run = generation\n        let isCurrent: ', '        let pxcCallAudio =')
# Keep genericSiri: the scoped SETUP routing below now uses this predicate.
audio_setup += part(r, '        let sendsCarLifeAudio =', '        if configuration.audioEnabled, configuration.usesCarLinkAAC,')
report=part(v,'    private func report(_ message:', '    // MARK: WebSocket framing').replace('private func report','func report',1)
start=part(v,'    func start(port:', '    func switchBrowserScreen')
start_impl=part(v,'    private func startOnQueue(', '        self.width = width;')+'        refreshAudioDemand() // fixture starts with an already subscribed viewer\n        _ = run\n    }\n'
assert 'configureCallbacks(self)' in start_impl and start_impl.index('stopOnQueue()')<start_impl.index('configureCallbacks(self)')
assert 'stamp: packet.browserClockMicroseconds, isCurrent: isCurrent' in r
assert 'self.generation == run, self.returningViewer != nil' in v
fixture=r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts
final class Resource {}
final class Source:DerPlayProvider { let descriptor=ProviderDescriptor(id:"fixture",version:"1",sdkMajor:1,capabilities:[.projectionSource]) }
struct BrowserDisplay { var supportsAAC: Bool? = nil; var audioMaxChannels: Int? = nil; var audioCurrentChannels: Int? = nil; var audioRate: Double? = nil }
protocol ReceiverMediaSession: AnyObject { var hasEventChannel:Bool {get} }
// SCOPED_AUDIO_PROTOCOL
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
    struct Profile: Equatable { let isExperimentalEasyConn: Bool; var usesGenericEasyConnMedia: Bool { isExperimentalEasyConn }; static let easyConnGeneric = Profile(isExperimentalEasyConn:true) }
    var motorcycleProfile: Profile? = nil
    init(audioEnabled: Bool = true, browserAudio: Bool = true, videoOutputPort: UInt16? = 1234) {
        self.audioEnabled = audioEnabled; self.browserAudio = browserAudio; self.videoOutputPort = videoOutputPort
    }
// EFFECTIVE_AUDIO_PROPERTY
}
protocol ReceiverNativePCMFormatSession: AnyObject { var prefersNativePCM16: Bool {get set}; var onNativePCMFormat: ((AVAudioPCMBuffer.Format)->Void)? {get set} }
protocol ReceiverCompatibleAACMediaSession: AnyObject { var compatibleMediaAAC: ((Data,UInt64,Int)->Bool)? {get set} }
protocol ReceiverAudioEvidenceSession: AnyObject { var audioEvidenceEnabled: Bool {get set}; var acceptedAudioEvidence:[ReceiverAudioStreamEvidence] {get} }
class AudioMediaBase {
    var onBrowserAudio: ((Int,AVAudioPCMBuffer,UInt64)->Void)?
}
final class AudioMedia: AudioMediaBase, ReceiverAudioEvidenceSession, ReceiverScopedAudioMediaSession {
    var hasEventChannel = false
    var scopedAudioRetired: (() -> Void)?
    var scopedDecodedAudio: ((ReceiverAudioSetupLifetime, AVAudioPCMBuffer, UInt64) -> Void)?
    var scopedCompatibleAAC: ((ReceiverAudioSetupLifetime, Data, UInt64, Int) -> Bool)?
    var scopedVehicleVoiceSink: ((ReceiverAudioSetupLifetime, String, UUID) -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)?

    var audioEvidenceEnabled=false
    var acceptedAudioEvidence:[ReceiverAudioStreamEvidence] { [] }
}
enum CarPlayControl { case select }
enum VideoCodec { case h264; var displayName: String { "H.264" } }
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
    var display: BrowserDisplay?
    var wantsAudio=true
    var microphoneCapable=false
    let streamStarted=true,usesAudioClock=true
    struct Flow {let acceptsAudio=true};let flow=Flow()
}
final class VideoOutputServer {
    let queue=DispatchQueue(label:"browser.fixture")
    var performance=BrowserPerformance.auto,showTouches=false,browserAudio=false
    var generation=UUID()
    var primaryBrowser: UUID?
    var onLog:((String)->Void)?,onState:((String)->Void)?,onKeyframeRequest:((String)->Void)?,onStaleBrowserSource:(()->Void)?
    var onAudioSinkReadiness: (()->Void)?
    var onDisplay:((BrowserDisplay?,UUID?)->Void)?,onStruggling:((String,String)->Void)?
    var onTouches:((String,[TouchPoint])->Void)?,onControl:((CarPlayControl)->Void)?
    var onTimedTouches: ((String, [TouchPoint], ProjectionTouchCapture) -> Void)?
    let fixtureClient=Client(); lazy var clients=[fixtureClient.id:fixtureClient];var wireRecipients:[UUID]=[];var wires:[Data]=[];var stopped=0; var pictures:[Data]=[]
    private var lastAudioFormatByStream: [Int:String] = [:]
    var microphoneMessages: [[String: Any]] = []
    func sendJSON(_ message:[String:Any],to client:Client) { microphoneMessages.append(message) }
// AUDIO_DEMAND
    var parameters = (codec: VideoCodec.h264, complete: true)
    let videoDiagnostics = ProjectionVideoDiagnostics()
    var width = 800, height = 480, fps = 30, viewerCount = 1
    var pictureStamps:[UInt64]=[]
    static func nowUs()->UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }
    func appendOnQueue(_ data:Data,codec:VideoCodec,arrivalUs:UInt64,adaptingAt:TimeInterval?=nil,nalRanges:[Range<Int>]?=nil){pictures.append(data);pictureStamps.append(arrivalUs)}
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
        func appendAAC(_ data: Data, rate: Int, run: UUID, setupLifetime: ReceiverAudioSetupLifetime? = nil, isCurrent: @escaping () -> Bool) -> Bool { preconditionFailure("Browser fixture must not send CarLife AAC") }
        func releaseRetiredAudio() { preconditionFailure("Browser fixture must not retire CarLife audio") }
        func callPlaybackSink(run: UUID, isCurrent: @escaping () -> Bool, setupCurrent: @escaping () -> Bool = { true }) -> ((AVAudioPCMBuffer?, UInt64) -> Void)? { preconditionFailure("Browser fixture must not route CarLife calls") }
        func voiceSessionID(run: UUID) -> UUID? { preconditionFailure("Browser fixture must not request CarLife voice") }
        func forwardVoice(_ buffer: AVAudioPCMBuffer?, sessionID: UUID, owner: UUID, scopeSession: Bool = false, isCurrent: @escaping () -> Bool) { preconditionFailure("Browser fixture must not forward CarLife voice") }
        func appendAudio(_ buffer: AVAudioPCMBuffer, stream: Int, run: UUID, setupLifetime: ReceiverAudioSetupLifetime? = nil, isCurrent: @escaping () -> Bool) {
            preconditionFailure("Browser fixture must not send CarLife audio")
        }
    }
    struct PXC {
        func scopedGenericProgramAudioOutput(isCurrent: @escaping @Sendable () -> Bool) -> ((AVAudioPCMBuffer, ReceiverAudioSetupLifetime) -> Void)? { preconditionFailure("Browser fixture must not create generic program output") }
        func genericAudioRetirementSink() -> (() -> Void)? { preconditionFailure("Browser fixture must not retire generic audio") }
        func wifiCallOutput(isCurrent: @escaping @Sendable () -> Bool, setupCurrent: @escaping @Sendable () -> Bool = { true }) -> ((AVAudioPCMBuffer?) -> Void)? { preconditionFailure("Browser fixture must not route EasyConn calls") }
        func wifiNavigationOutput(isCurrent: @escaping @Sendable () -> Bool, setupCurrent: @escaping @Sendable () -> Bool = { true }) -> ((AVAudioPCMBuffer?, UInt64) -> Void)? { preconditionFailure("Browser fixture must not route EasyConn navigation") }
        func wifiAudioOutput(isCurrent: @escaping @Sendable () -> Bool) -> ((AVAudioPCMBuffer) -> Void)? {
            preconditionFailure("Browser fixture must not send PXC audio")
        }
    }
    let carLife = CarLife()
    let motorcyclePXC = PXC()
    let browser=VideoOutputServer();var presses=0,keys=0,touchEvents=0
    var videoOutput: VideoOutputServer { browser }
    struct NativePCMFormatSnapshot { init(_ format: AVAudioPCMBuffer.Format) {} }
    var onNativePCMFormat: ((NativePCMFormatSnapshot)->Void)?
    func connectAudio(_ media: AudioMediaBase, id: UUID, configuration: AudioConfiguration = AudioConfiguration()) {
        let delivery = runtime.sessions.deliveryLifetime(id:id)!
        // ACTUAL_AUDIO_SETUP
        if let scoped = media as? any ReceiverScopedAudioMediaSession {
            precondition(scoped.scopedAudioRetired == nil && scoped.scopedDecodedAudio == nil && scoped.scopedCompatibleAAC == nil && scoped.scopedVehicleVoiceSink == nil, "browser/local fixture must not install vehicle-scoped SETUP routing")
        }
    }
    var onAudioSinkReadiness: (()->Void)?
    var onVideoOutputState:((String)->Void)?,onBrowserDisplay:((BrowserDisplay?,UUID?)->Void)?
    var onStaleBrowserSource:(()->Void)?,onBrowserStruggling:((String,String)->Void)?
    var inputState=ProjectionInputState(contactCount:10)
    var touchDiagnostics = ProjectionTouchDiagnostics()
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
        let h=Host();var reports:[String]=[],displays=0,struggles=0,stale=0
        h.onVideoOutputState={reports.append($0)};h.onBrowserDisplay={_,_ in displays+=1};h.onBrowserStruggling={_,_ in struggles+=1};h.onStaleBrowserSource={stale+=1}
        h.queue.sync{h.start()};h.browser.queue.sync{}
        let oldRun=h.generation
        // Queue old UI work while main is busy. Also queue owner-side requests
        // after retirement, by invoking saved callbacks on the owner queue itself.
        h.browser.queue.sync { h.browser.report("old");h.browser.onDisplay?(nil,nil);h.browser.onStruggling?("old","old");h.browser.onStaleBrowserSource?() }
        let oldControl=h.browser.onControl!,oldKey=h.browser.onKeyframeRequest!,oldTouch=h.browser.onTouches!
        h.browser.queue.suspend()
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:1,stamp:10,isCurrent:{h.runtime.isCurrent(oldRun)})
        h.queue.sync{h.retire();h.start();oldControl(.select);oldKey("old");oldTouch("old",[TouchPoint(id:1,x:0.2,y:0.2)])}
        h.browser.queue.resume();h.browser.queue.sync{};h.queue.sync{}
        let run=h.generation
        h.browser.queue.sync{h.browser.report("new");h.browser.onDisplay?(nil,nil);h.browser.onStruggling?("new","new");h.browser.onStaleBrowserSource?();h.browser.onControl?(.select);h.browser.onKeyframeRequest?("new");h.browser.onTimedTouches?("new",[TouchPoint(id:2,x:0.5,y:0.5)],ProjectionTouchCapture())}
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:1,stamp:11,isCurrent:{h.runtime.isCurrent(run)})
        h.browser.queue.sync{};h.queue.sync{}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        // The old stale-source callback could have reached main before retirement,
        // but may not report on main once the old run has retired.
        precondition(reports==["new"] && displays==1 && struggles==1 && stale==1)
        h.queue.sync{precondition(h.presses==1 && h.keys==1 && h.input.reports.count==1 && h.input.reports[0].filter(\.down).count==1)}
        h.browser.queue.sync{precondition(h.browser.wires.count==1 && h.browser.wires[0].first==3 && h.browser.stopped==2)}
        // Run the actual NativeReceiver audio setup and browser PCM code.
        // Legacy read EOF retains media, terminal retirement rejects packets
        // already queued as well as subsequent decoder callbacks.
        let oldMedia=AudioMedia(), newMedia=AudioMedia(), oldID=UUID(), newID=UUID()
        h.queue.sync {
            precondition(h.runtime.sessions.admit(id:oldID,connection:Resource(),session:Resource()))
            h.connectAudio(oldMedia,id:oldID)
            precondition(oldMedia.audioEvidenceEnabled)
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
        let beforeIngress = VideoOutputServer.nowUs()
        h.browser.append(Data([4]),codec:.h264, isCurrent:{h.runtime.isCurrent(run) && newDelivery.isMediaCurrent})
        let afterIngress = VideoOutputServer.nowUs()
        Thread.sleep(forTimeInterval:0.04)
        let beforeResume = VideoOutputServer.nowUs()
        h.browser.queue.resume()
        h.browser.queue.sync { precondition(h.browser.wires.count==3); precondition(h.browser.pictures == [Data([1]),Data([4])], "retired queued video must not reach browser"); precondition(h.browser.pictureStamps.count == 2 && (beforeIngress...afterIngress).contains(h.browser.pictureStamps[1]) && h.browser.pictureStamps[1] < beforeResume, "video timestamp must precede queue delay") }
        print("PASS browser ingress timestamp survives suspended queue and retired-source rejection")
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
        h.browser.queue.sync { h.browser.clients[h.browser.fixtureClient.id]!.wantsAudio = false; h.browser.refreshAudioDemand() }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:18,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count == 6); h.browser.clients[h.browser.fixtureClient.id]!.wantsAudio = true; h.browser.refreshAudioDemand() }
        // A queued packet from before a subscription retirement must not be
        // delivered after the same viewer opts in again, even within one media run.
        h.browser.queue.sync {
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:19,isCurrent:{true})
            h.browser.clients[h.browser.fixtureClient.id]!.wantsAudio = false; h.browser.refreshAudioDemand()
            h.browser.clients[h.browser.fixtureClient.id]!.wantsAudio = true; h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync { precondition(h.browser.wires.count == 6) }
        h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:20,isCurrent:{true})
        h.browser.queue.sync { precondition(h.browser.wires.count == 7) }
        print("PASS: queued PCM rejected across browser subscription retirement and re-admission")
        // Joining or re-subscribing a different viewer must not interrupt
        // a stable viewer or deliver the pre-join packet to the newcomer.
        let newClient = Client()
        h.browser.queue.sync {
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:20,isCurrent:{true})
            h.browser.clients[newClient.id] = newClient; h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 8)
            precondition(h.browser.wireRecipients.last == h.browser.clients[h.browser.fixtureClient.id]!.id)
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:21,isCurrent:{true})
            h.browser.clients[newClient.id]!.wantsAudio = false; h.browser.refreshAudioDemand()
            h.browser.clients[newClient.id]!.wantsAudio = true; h.browser.refreshAudioDemand()
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 9)
            precondition(h.browser.wireRecipients.last == h.browser.clients[h.browser.fixtureClient.id]!.id)
            h.browser.appendAudio(AVAudioPCMBuffer(),stream:2,stamp:22,isCurrent:{true})
        }
        h.browser.queue.sync {
            precondition(h.browser.wires.count == 11)
            precondition(Set(h.browser.wireRecipients.suffix(2)) == Set(h.browser.clients.values.map(\.id)))
            h.browser.clients.removeValue(forKey:newClient.id); h.browser.refreshAudioDemand()
            h.browser.wires.removeLast(4); h.browser.wireRecipients.removeLast(4)
        }
        print("PASS: independent viewer join, re-subscription and stable viewer continuity")
        // Actual AAC packet construction, same ticket/retirement and all-subscriber policy.
        let aacServer = VideoOutputServer(); let aacClient = aacServer.fixtureClient
        aacServer.queue.sync {
            aacServer.browserAudio = true; aacClient.display = BrowserDisplay(supportsAAC:true, audioMaxChannels:2, audioCurrentChannels:2, audioRate:48000)
            aacServer.refreshAudioDemand()
            precondition(aacServer.appendAAC(Data([1,2,3]),rate:48000,stamp:100,isCurrent:{true}))
        }
        aacServer.queue.sync {
            precondition(aacServer.wires.count == 1 && aacServer.wires[0][0] == 6 && aacServer.wires[0][14] == 102)
            precondition(aacServer.wires[0].suffix(3) == Data([1,2,3]))
            let incompatible = Client(); aacServer.clients[incompatible.id] = incompatible; aacServer.refreshAudioDemand()
            precondition(!aacServer.appendAAC(Data([1]),rate:48000,stamp:101,isCurrent:{true}))
            aacServer.clients.removeValue(forKey:incompatible.id); aacServer.refreshAudioDemand()
            precondition(aacServer.appendAAC(Data([1]),rate:48000,stamp:102,isCurrent:{true}))
            aacClient.wantsAudio = false; aacServer.refreshAudioDemand(); aacClient.wantsAudio = true; aacServer.refreshAudioDemand()
        }
        aacServer.queue.sync { precondition(aacServer.wires.count == 1) }
        print("PASS: AAC wire, mixed-client PCM fallback and subscription retirement")

        let privateAudio = VideoOutputServer()
        let primary = Client(), other = Client()
        privateAudio.queue.sync {
            privateAudio.clients = [primary.id: primary, other.id: other]
            privateAudio.browserAudio = true
            privateAudio.primaryBrowser = primary.id
            privateAudio.refreshAudioDemand()
            precondition(privateAudio.callAudioRecipient() == primary.id)
            privateAudio.appendAudio(AVAudioPCMBuffer(), stream: 100, stamp: 51, recipient: primary.id, isCurrent: { true })
        }
        privateAudio.queue.sync {
            precondition(privateAudio.wireRecipients == [primary.id])
            privateAudio.appendAudio(AVAudioPCMBuffer(), stream: 100, stamp: 52, recipient: primary.id, isCurrent: { true })
            privateAudio.clients.removeValue(forKey: primary.id)
            privateAudio.primaryBrowser = other.id
            privateAudio.refreshAudioDemand()
            precondition(privateAudio.callAudioRecipient() == other.id)
            privateAudio.appendAudio(AVAudioPCMBuffer(), stream: 100, stamp: 53, recipient: primary.id, isCurrent: { true })
        }
        privateAudio.queue.sync { precondition(privateAudio.wireRecipients == [primary.id]) }
        print("PASS: private audio reaches only its selected viewer and is retired on primary switch")
        var microphonePCM: [Data] = []
        privateAudio.queue.sync {
            other.microphoneCapable = true
            privateAudio.refreshAudioDemand()
            precondition(privateAudio.supportsCallMicrophone(recipient: other.id))
        }
        let stopMic = privateAudio.startCallMicrophone(recipient: other.id, rate: 16_000,
            receive: { microphonePCM.append($0) }, unavailable: { preconditionFailure("unexpected fallback") },
            isCurrent: { true })
        let sample = Data(repeating: 19, count: 640)
        let micPacket: Data = privateAudio.queue.sync {
            let id = UUID(uuidString: privateAudio.microphoneMessages.last!["id"] as! String)!
            var uuid = id.uuid
            let packet = withUnsafeBytes(of: &uuid) { Data($0) } + sample
            privateAudio.receiveCallMicrophone(packet, from: primary)
            privateAudio.receiveCallMicrophone(Data(repeating: 0, count: 16) + sample, from: other)
            privateAudio.receiveCallMicrophone(Data(packet.dropLast()), from: other)
            precondition(microphonePCM.isEmpty)
            privateAudio.receiveCallMicrophone(packet, from: other)
            precondition(microphonePCM == [sample])
            return packet
        }
        stopMic()
        privateAudio.queue.sync {
            privateAudio.receiveCallMicrophone(micPacket, from: other)
            precondition(microphonePCM == [sample])
            precondition(privateAudio.microphoneMessages.last?["rate"] as? Int == 0)
        }
        print("PASS: browser microphone rejects wrong viewer, call token, packet size and retired streams")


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
        // A nil external port with both audio flags on is explicit local native
        // playback (Recovery29), not a browser forwarding session. Its accepted
        // stream metadata may be recorded without installing a browser callback.
        // Disabling audio or opting out must still suppress both paths.
        let disabled=AudioMedia(), local=AudioMedia(), optedOut=AudioMedia()
        let localDisabled=AudioMedia(), localOptedOut=AudioMedia()
        h.queue.sync {
            h.connectAudio(disabled,id:newID,configuration:AudioConfiguration(audioEnabled:false))
            h.connectAudio(local,id:newID,configuration:AudioConfiguration(videoOutputPort:nil))
            h.connectAudio(optedOut,id:newID,configuration:AudioConfiguration(browserAudio:false))
            h.connectAudio(localDisabled,id:newID,configuration:AudioConfiguration(audioEnabled:false,videoOutputPort:nil))
            h.connectAudio(localOptedOut,id:newID,configuration:AudioConfiguration(browserAudio:false,videoOutputPort:nil))
            for media in [disabled, local, optedOut, localDisabled, localOptedOut] {
                precondition(media.onBrowserAudio == nil, "non-forwarding configuration installed browser audio callback")
            }
            precondition(local.audioEvidenceEnabled, "explicit local audio must retain accepted stream metadata")
            for media in [disabled, optedOut, localDisabled, localOptedOut] {
                precondition(!media.audioEvidenceEnabled, "disabled or opted-out configuration enabled audio evidence")
            }
        }
        print("PASS: explicit local audio evidence without browser forwarding; local and browser disabled/opted-out isolation")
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
        print("PASS: actual browser callback install/retirement, old release/control/keyframe/display/struggle/status suppressed; current callbacks and PCM packets delivered")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);ext='dylib' if sys.platform=='darwin' else 'so'
 sdk='DerPlayIntegrationContracts';core='DerPlayCore'
 for name,deps in [(sdk,[]),(core,['-I',tmp,'-L',tmp,'-l'+sdk])]:
  sources=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
  subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*deps,*map(str,sources)],check=True)
 config=(root/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
 effective_audio=part(config,'    var effectiveBrowserAudio:', '    var usesCarLinkAAC:') + part(config,'    var fixedProtocolMusicSampleRates:', '    var motorcycleAddress:')
 ports=(root/'App/DerPlay/Adapters/ReceiverProjectionSource.swift').read_text()
 scoped=part(ports,'public protocol ReceiverScopedAudioMediaSession:', '/// Optional access to the negotiated').replace('public protocol','protocol',1)
 (p/'Test.swift').write_text(fixture.replace('// SCOPED_AUDIO_PROTOCOL',scoped).replace('// EFFECTIVE_AUDIO_PROPERTY',effective_audio).replace('// AUDIO_DEMAND',audio_demand).replace('// PACKET',next(line.strip().replace('private enum','enum',1) for line in v.splitlines() if 'private enum BrowserPacket:' in line)).replace('// TIMESTAMP',part(v,'    private static func appendTimestamp(', '    private func deliver(')).replace('// SERVER',start+start_impl+report+video+audio+mic).replace('// HOST',callbacks+press+key+touch).replace('// ACTUAL_AUDIO_SETUP',audio_setup)+helper)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+sdk,'-l'+core,str(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
