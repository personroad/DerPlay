#!/usr/bin/env python3
"""Compile the real coarse engine with recording platform endpoints.

No real Network.framework, credentials, crypto, codecs, or vehicle is exercised.
The existing control pump and Core admission/retirement have separate tests.
"""
from pathlib import Path
import os, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
receiver=(root/'App/NativeReceiver.swift').read_text()
start=receiver.index('    private func startCarWithin(')
end=receiver.index('    private func reportStartupMilestone(',start)
actual_start=receiver[start:end]
start=receiver.index('            self.stopOnQueue()',receiver.index('    func start(configuration:'))
end=receiver.index('\n        }\n    }',start)
actual_selection=receiver[start:end]
fixture=r'''
import Foundation
import DerPlayIntegrationContracts
import DerPlayCore
public final class NWConnection {
    enum Endpoint { case hostPort(String,Int) };let endpoint=Endpoint.hostPort("peer",1234)
    var cancelled=0;func cancel(){cancelled+=1}
    var sent:[Data]=[]; var ready:(()->Void)?; var terminal:(()->Void)?; var read:((Data)->Void)?; var eof:(()->Void)? }
struct ReceiverConfiguration {
    enum Codec { case h264, h265; var displayName:String { "fixture" } }
    var requiresBrowserAudioReadiness=false; var effectiveBrowserAudio=false; var requiresCarLifeAudioReadiness=false; var requiresEasyConnAudioReadiness=false
    var audioEnabled=true; var width=800; var height=480; var maxFPS=30; var videoCodec:Codec = .h265
    var deviceID="fixture-id"; var name="fixture-name"; var port:UInt16=12345
    struct MotorcycleProfile { enum Transport { case kove450RRH264 }; let transport: Transport }
    var motorcycleProfile: MotorcycleProfile?
    var ninebotAddress:String?; var tracksLocalOpeningPicture=false; var externalMapEnabled=false
    static let discoveryType="_fixture._tcp."
}
final class Resource {}
final class NativeReceiver {
    typealias SourceFactory = (DispatchQueue, ReceiverConfiguration) -> ReceiverProjectionSource
    typealias SessionState = ReceiverControlSession
    let sourceFactory:SourceFactory?
    let requiresAccessoryIdentity: Bool
    let queue=DispatchQueue(label:"fixture.owner")
    let runtime=DerPlayRuntime<NWConnection,SessionState,ReceiverProjectionSource,String,Resource>(maximumConnections:1,
        outputs:OutputLifecycle(resources:Resource(),startupOrder:["output"],shutdownOrder:[],shutdownActions:[:]))
    var sessionManager:SessionManager<NWConnection,SessionState>{runtime.sessions}
    var generation:UUID{runtime.generation}
    var usesKoveVideoLifecycle=false
    var stopDuringOutputStartup=false
    var reinstallDuringOutputStartup: ReceiverProjectionSource?
    struct InputState { mutating func configure(width:Int,height:Int){} }
    var inputState=InputState()
    var outputsStarted=0, failures=0, mediaConfigured=0, commands=0, retired=0, listening=0, milestones=0
    var onLog:((String)->Void)?;var onControlVerified:(()->Void)?
    init(sourceFactory:SourceFactory?, requiresAccessoryIdentity:Bool=true) { self.sourceFactory=sourceFactory; self.requiresAccessoryIdentity=sourceFactory != nil && requiresAccessoryIdentity }
    func log(_ message:String){}
    func reportFailure(_ message:String){failures+=1}
    func fail(_ message:String){stopOnQueue();reportFailure(message)}
    func stopOnQueue(){runtime.stop(cancelListener:{$0.stop()},resetBeforeOutputs:{},resetAfterOutputs:{},cancelConnection:{$0.cancel()},stopSession:{$0.stopMedia()})}
    func reportStartupMilestone(_ m:ProjectionStartupMilestone){milestones+=1}
    func configureMedia(_ media:any ReceiverMediaSession,state:SessionState,sessionID:UUID,configuration:ReceiverConfiguration){mediaConfigured+=1}
    func handleCarWithinCommand(type:String,url:String?,state:SessionState){commands+=1}
    func retireDiagnosticControl(_ state:SessionState){if state.retireVerification(){retired+=1}}
    func makeAudioPolicy()->any ProjectionAudioPolicy{Policy()}
    func start(configuration:ReceiverConfiguration, identity:AccessoryIdentity?=AccessoryIdentity()){
        let listening: ((UInt16)->Void)? = { _ in self.listening+=1 }
        let preferredViewer: UUID? = nil
        let requestNinebotNavigation: (() -> Void)? = nil
        let advertise = true
// ACTUAL_SELECTION
    }
    func startBrowserAudioPreflight(configuration:ReceiverConfiguration,preferredViewer:UUID?,launch:@escaping (ReceiverConfiguration)->Void){ fatalError("not a browser fixture") }
    func startExternalAudioPreflight(configuration:ReceiverConfiguration,launch:@escaping (ReceiverConfiguration)->Void){ fatalError("not a CarLife fixture") }
    func startOutputs(configuration:ReceiverConfiguration,preferredViewer:UUID?,requestNinebotNavigation:(()->Void)?) {
        runtime.startOutputs(actions:["output":{
            precondition(self.runtime.sourceDescriptor != nil, "output started without a Core-owned source")
            self.outputsStarted+=1
            if self.stopDuringOutputStartup { self.stopOnQueue() }
            if let replacement=self.reinstallDuringOutputStartup {
                self.stopOnQueue()
                try! self.runtime.installSource(replacement)
            }
        }])
    }
// ACTUAL_START
}
enum Failure:Error { case fixture }
struct AirPlayCredentials { static var fail=false; let identifier="fixture"; let signingKey=Key(); struct Key { let publicKey=PublicKey() }; struct PublicKey { let rawRepresentation=Data([1,2]) }; init() throws { if Self.fail { throw Failure.fixture } } }
struct ReceiverAudioFormat { let sampleRate:Int; init(bits:UInt64) throws { sampleRate=Int(bits>>24) } }
struct NativeAudioDecoder { static var count=0; init(format:ReceiverAudioFormat) throws { Self.count+=1 } }
struct NativeOpusEncoder { static var fail=false; static var count=0; init(rate:Int) throws { if Self.fail { throw Failure.fixture }; Self.count+=1 } }
public struct AccessoryIdentity {}
public final class AVAudioPCMBuffer {}
public enum VideoCodec { case h264, h265 }
final class CarPlayMediaSession: ReceiverMediaSession {
    var videoSourceID:UUID?;var videoSourceActive=false;var hasEventChannel=false
    var onLog:((String)->Void)?;var onBrowserAudio:((Int,AVAudioPCMBuffer,UInt64)->Void)?;var onVideo:((Data,VideoCodec)->Void)?
    var onVideoSourceState:((UUID,Bool)->Void)?;var onStartupMilestone:((ProjectionStartupMilestone)->Void)?
    func requestKeyFrame()->Bool { false };func sendPixelContacts(_ c:[ProjectionPixelContact]){};func sendControl(_ c:ProjectionControlCommand){};func sendPlayback(_ a:ProjectionPlaybackAction){};func setNightMode(_ n:Bool){}
}
enum CarWithinInfoEntry { static func features(audio:Bool)->UInt64 { audio ? 0x100000002 : 0 }; static func declarationEvidence(_ data:Data)->String { "fixture" } }
enum CarPlayInfoHostAdapter { static func build(_ c:ReceiverConfiguration)->[String:Int] { ["width":c.width] } }
func CWL(_ s:String,_ a:[String]=[])->String { s }
final class CarWithinControlSession: ReceiverControlSessionPort {
    var receiverMedia:(any ReceiverMediaSession)?;var peerAddress="";var onStartupMilestone:((ProjectionStartupMilestone)->Void)?
    func retireVerification()->Bool { true };func stopMedia(retire:Bool) { if retire { receiverMedia=nil } }
    let credentials:AirPlayCredentials?; let audioEnabled:Bool; let hevc:Bool; let verified:Bool; let picture:Bool
    init(credentials:AirPlayCredentials?,queue:DispatchQueue,audioEnabled:Bool,hevc:Bool,audioPolicy:any ProjectionAudioPolicy,useVerifiedStreams:Bool,tracksOpeningPicture:Bool,useUptimeClock:Bool=false) { self.credentials=credentials;self.audioEnabled=audioEnabled;self.hevc=hevc;verified=useVerifiedStreams;picture=tracksOpeningPicture }
    func receive(_ data:Data,identity:AccessoryIdentity,makeInfo:() throws->Data,configureMedia:(any ReceiverMediaSession)->Void,onCommand:(String,String?)->Void,send:(Data)->Void,onVerified:()->Void,log:(String)->Void) throws { if data.isEmpty { throw Failure.fixture };send(try makeInfo());let media=CarPlayMediaSession();receiverMedia=media;configureMedia(media);onCommand("fixture",nil);onVerified() }
}
final class CarWithinControlListener {
    struct Advertisement { let name:String;let deviceID:String;let discoveryType:String;let airPlayTXT:[String:String] }
    static var last:CarWithinControlListener?; let advertisement:Advertisement?; let current:()->Bool; let ready:(UInt16)->Void; let failure:(String)->Void; let connection:(NWConnection)->Void; var stopped=false
    init(queue:DispatchQueue,advertisement:Advertisement?,isCurrent:@escaping ()->Bool,localize:@escaping(String,[String])->String,log:@escaping(String)->Void,mainLog:@escaping(String)->Void,onReady:@escaping(UInt16)->Void,onFailure:@escaping(String)->Void,onConnection:@escaping(NWConnection)->Void) {self.advertisement=advertisement;current=isCurrent;ready=onReady;failure=onFailure;connection=onConnection;Self.last=self}
    func start(port:UInt16?) { if current(){ ready(port ?? 23456) } }
    func stop(){stopped=true}
}
enum CarWithinControlConnection {
    static func start(_ c:NWConnection,queue:DispatchQueue,isCurrent:@escaping(NWConnection)->Bool,onReady:@escaping(NWConnection)->Void,onTerminal:@escaping(NWConnection)->Void){ c.ready={if isCurrent(c){onReady(c)}};c.terminal={if isCurrent(c){onTerminal(c)}} }
    static func receive(_ c:NWConnection,isCurrent:@escaping()->Bool,process:@escaping(Data)throws->Void,finish:@escaping()->Void,reject:@escaping(Error)->Void){c.read={if isCurrent(){do{try process($0)}catch{reject(error)}}};c.eof={if isCurrent(){finish()}}}
    static func send(_ wire:Data,connection:NWConnection,onFailure:@escaping(Error)->Void){connection.sent.append(wire)}
}
struct Policy:ProjectionAudioPolicy {
    func microphone(streamType:Int,audioType:String,inputRequested:Bool,dataPort:Int?,isAAC:Bool,channels:Int)->ProjectionMicrophoneDecision { fatalError("not invoked") }
    func route(browserAvailable:Bool,privatePlayback:Bool,microphoneRequested:Bool)->ProjectionAudioRoute { .local }
    func makePlaybackFlow()->any ProjectionAudioPlaybackFlow { fatalError("not invoked") }
}
final class ReplacementSession: ReceiverControlSessionPort {
    var receiverMedia: (any ReceiverMediaSession)?
    var peerAddress = ""
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)?
    var stops = 0
    var onStop: (() -> Void)?
    func retireVerification() -> Bool { true }
    func stopMedia(retire: Bool) {
        stops += 1
        if stops == 1 { onStop?() }
        if retire { receiverMedia = nil }
    }
    func receive(_ data: Data, identity: AccessoryIdentity, makeInfo: () throws -> Data,
                 configureMedia: (any ReceiverMediaSession) -> Void,
                 onCommand: (String, String?) -> Void, send: (Data) -> Void,
                 onVerified: () -> Void, log: (String) -> Void) throws {}
}
final class ReplacementEngine: ReceiverProjectionEngine {
    private let metadata: ProviderDescriptor
    var duringDescriptor: (() -> Void)?
    var descriptor: ProviderDescriptor { duringDescriptor?(); return metadata }
    var requiresAccessoryIdentity = true
    var receivedIdentity: Bool?
    init(sdkMajor: Int = 1) { metadata = ProviderDescriptor(id: "replacement", version: "1", sdkMajor: sdkMajor, capabilities: [.projectionSource]) }
    var connection: ((NWConnection) -> Void)?
    var emit: ((any ReceiverMediaSession) -> Void)?
    var eof: (() -> Void)?
    var onStop: (() -> Void)?
    var session: ReplacementSession?
    var duringMakeSession: (() -> Void)?
    var terminal: (() -> Void)?
    var starts = 0
    var stops = 0
    func start(advertise: Bool, isCurrent: @escaping () -> Bool, log: @escaping (String) -> Void,
               mainLog: @escaping (String) -> Void, onReady: @escaping (UInt16) -> Void,
               onFailure: @escaping (String) -> Void, onConnection: @escaping (NWConnection) -> Void) {
        starts += 1
        connection = onConnection
        if isCurrent() { onReady(34567) }
    }
    func makeSession(audioPolicy: any ProjectionAudioPolicy, useVerifiedStreams: Bool) -> ReceiverControlSession {
        let state = ReplacementSession()
        session = state
        duringMakeSession?()
        return ReceiverControlSession(state)
    }
    func attach(_ connection: NWConnection, state: ReceiverControlSession, identity: AccessoryIdentity?,
                isTransportCurrent: @escaping (NWConnection) -> Bool, isReceiving: @escaping (NWConnection) -> Bool,
                onReady: @escaping () -> Void, configureMedia: @escaping (any ReceiverMediaSession) -> Void,
                onCommand: @escaping (String, String?) -> Void, onVerified: @escaping () -> Void,
                onReadEnd: @escaping (NWConnection) -> Void, onTerminal: @escaping (NWConnection) -> Void,
                log: @escaping (String) -> Void) {
        receivedIdentity = identity != nil
        // Deliberately deliver callbacks without consulting isReceiving, to
        // test the real host boundary after EOF or source replacement.
        emit = { media in onReady(); configureMedia(media); onCommand("fixture", nil); onVerified() }
        eof = { onReadEnd(connection) }
        terminal = { onTerminal(connection) }
        onStop = {
            // A replacement engine may synchronously notify its terminal
            // callbacks during stop. Core must already own retirement.
            precondition(!isReceiving(connection) && !isTransportCurrent(connection))
            onReadEnd(connection)
            onTerminal(connection)
        }
    }
    func stop() { stops += 1; onStop?(); onStop = nil }
}
@main struct Test {
 static func main() throws {
    var cfg=ReceiverConfiguration(); cfg.tracksLocalOpeningPicture=true
    let absent=ReceiverAppHost.makeReceiver(includeCarWithin:false)
    precondition(absent.sourceFactory == nil && CarWithinControlListener.last == nil)
    for mode in 0...2 {
        precondition(ReceiverAppHost.supportsProjection(mode: mode, hasLocalSource: false) == (mode == 2))
        precondition(ReceiverAppHost.supportsProjection(mode: mode, hasLocalSource: true))
    }
    precondition(!ReceiverAppHost.supportsProjection(mode: -1, hasLocalSource: true))
    let host=ReceiverAppHost.makeReceiver()
    let source=host.sourceFactory!(DispatchQueue(label:"fixture"),cfg);let engine=source.implementation
    precondition(source.descriptor.id=="carwithin")
    var current=true, port:UInt16?, failures=0, log:[String]=[]
    func start(_ advertise:Bool) { engine.start(advertise:advertise,isCurrent:{current},log:{log.append($0)},mainLog:{_ in},onReady:{port=$0},onFailure:{_ in failures+=1},onConnection:{_ in}) }
    AirPlayCredentials.fail=true;start(true);precondition(failures==1 && CarWithinControlListener.last==nil)
    AirPlayCredentials.fail=false;NativeOpusEncoder.fail=true;start(true);precondition(failures==2 && CarWithinControlListener.last==nil)
    NativeOpusEncoder.fail=false;start(true);let listener=CarWithinControlListener.last!;precondition(port==12345 && listener.advertisement?.airPlayTXT["pk"]=="0102" && NativeOpusEncoder.count==3)
    let s=engine.makeSession(audioPolicy:Policy(),useVerifiedStreams:true);let concrete=s.implementation as! CarWithinControlSession;precondition(concrete.credentials != nil && concrete.audioEnabled && concrete.hevc && concrete.verified && concrete.picture)
    s.peerAddress="peer";precondition(concrete.peerAddress=="peer")
    let denied = NWConnection(); var deniedTerminal = 0
    precondition(engine.requiresAccessoryIdentity)
    engine.attach(denied,state:s,identity:nil,isTransportCurrent:{_ in true},isReceiving:{_ in true},onReady:{fatalError("missing identity admitted")},configureMedia:{_ in fatalError("missing identity configured media")},onCommand:{_,_ in fatalError("missing identity dispatched command")},onVerified:{fatalError("missing identity verified")},onReadEnd:{_ in fatalError("missing identity read")},onTerminal:{_ in deniedTerminal+=1},log:{log.append($0)})
    precondition(denied.cancelled == 1 && deniedTerminal == 1 && denied.ready == nil && denied.read == nil)
    let c=NWConnection();var ready=0,media=0,commands=0,verified=0,eof=0,terminal=0;var receiving=true
    engine.attach(c,state:s,identity:AccessoryIdentity(),isTransportCurrent:{_ in current},isReceiving:{_ in current && receiving},onReady:{ready+=1},configureMedia:{_ in media+=1},onCommand:{_,_ in commands+=1},onVerified:{verified+=1},onReadEnd:{_ in eof+=1},onTerminal:{_ in terminal+=1},log:{log.append($0)})
    c.ready?(); c.read?(Data([1]));precondition(s.media === concrete.receiverMedia);precondition(ready==1 && media==1 && commands==1 && verified==1 && c.sent.count==1)
    let info=try PropertyListSerialization.propertyList(from:c.sent[0],format:nil) as? [String:Int];precondition(info?["width"]==800)
    c.read?(Data());precondition(log.contains("控制连接被拒绝：{1}"));c.eof?();receiving=false;c.read?(Data([1]));c.terminal?();precondition(eof==1 && terminal==1 && c.sent.count==1)
    s.stopMedia(retire:true);precondition(s.media==nil);current=false;source.stop();c.ready?();c.terminal?();precondition(listener.stopped && ready==1 && terminal==1)
    current=true;start(false);precondition(CarWithinControlListener.last?.advertisement==nil && (engine.makeSession(audioPolicy:Policy(),useVerifiedStreams:false).implementation as! CarWithinControlSession).credentials==nil);engine.stop()
    // The same production host can select a different engine without changing
    // NativeReceiver/Core or compiling the CarWithin adapter into the test path.
    var replacementEngine: ReplacementEngine?
    let replacementHost = ReceiverAppHost.makeReceiver(sourceFactory: { queue, _ in
        let engine = ReplacementEngine()
        replacementEngine = engine
        return ReceiverProjectionSource(engine)
    })
    replacementHost.queue.sync {
        replacementHost.start(configuration: cfg)
        precondition(replacementEngine?.starts == 1)
        precondition(replacementHost.runtime.sourceDescriptor?.id == "replacement")
        precondition(replacementHost.outputsStarted == 1 && replacementHost.listening == 1)
        replacementHost.stopOnQueue()
        precondition(replacementEngine?.stops == 1)
        precondition(replacementHost.runtime.sourceDescriptor == nil)
    }
    // A retired source must not be invoked at all after output startup stops the run.
    let stoppedDuringStart = ReplacementEngine()
    let interrupted = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(stoppedDuringStart) })
    interrupted.queue.sync {
        interrupted.stopDuringOutputStartup = true
        interrupted.start(configuration: cfg)
        precondition(stoppedDuringStart.starts == 0 && stoppedDuringStart.stops == 1)
        precondition(interrupted.runtime.sourceDescriptor == nil && interrupted.listening == 0)
    }
    // Re-registering the same handle after retirement must not permit the old
    // activation to start a listener in the new generation.
    let reinstalledEngine = ReplacementEngine()
    let sameHandle = ReceiverProjectionSource(reinstalledEngine)
    let reinstalled = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in sameHandle })
    reinstalled.queue.sync {
        reinstalled.reinstallDuringOutputStartup = sameHandle
        reinstalled.start(configuration: cfg)
        precondition(reinstalledEngine.starts == 0 && reinstalledEngine.stops == 1)
        precondition(reinstalled.runtime.isSourceCurrent(sameHandle) && reinstalled.listening == 0)
        reinstalled.reinstallDuringOutputStartup = nil
        reinstalled.stopOnQueue()
    }
    // A replacement factory can synchronously stop the run before admission.
    let factoryEngine = ReplacementEngine()
    let factoryHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(factoryEngine) })
    factoryHost.queue.sync {
        factoryHost.start(configuration: cfg)
        factoryEngine.duringMakeSession = { [weak factoryHost] in factoryHost?.stopOnQueue() }
        let connection = NWConnection()
        factoryEngine.connection?(connection)
        precondition(connection.cancelled == 1 && factoryEngine.session?.stops == 1)
        precondition(factoryEngine.emit == nil && factoryHost.sessionManager.sessionValues.isEmpty)
        precondition(factoryHost.runtime.sourceDescriptor == nil)
        factoryEngine.duringMakeSession = nil
        factoryHost.start(configuration: cfg)
        factoryEngine.connection?(NWConnection())
        precondition(factoryEngine.emit != nil && factoryHost.sessionManager.connectionCount == 1)
        factoryHost.stopOnQueue()
    }
    // Retire the run while the selected source is being constructed.
    let constructionEngine = ReplacementEngine()
    weak var constructionHostRef: NativeReceiver?
    var retireConstruction = true
    let constructionHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in
        if retireConstruction { constructionHostRef?.stopOnQueue() }
        return ReceiverProjectionSource(constructionEngine)
    })
    constructionHostRef = constructionHost
    constructionHost.queue.sync {
        constructionHost.start(configuration: cfg)
        precondition(constructionEngine.starts == 0 && constructionEngine.stops == 1)
        precondition(constructionHost.runtime.sourceDescriptor == nil && constructionHost.outputsStarted == 0)
        retireConstruction = false
        constructionHost.start(configuration: cfg)
        precondition(constructionEngine.starts == 1 && constructionHost.outputsStarted == 1)
        constructionHost.stopOnQueue()
    }
    // Retire the run while reading the injected provider descriptor.
    let descriptorEngine = ReplacementEngine()
    let descriptorHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(descriptorEngine) })
    descriptorHost.queue.sync {
        descriptorEngine.duringDescriptor = { [weak descriptorHost] in descriptorHost?.stopOnQueue() }
        descriptorHost.start(configuration: cfg)
        precondition(descriptorEngine.starts == 0 && descriptorEngine.stops == 1)
        precondition(descriptorHost.runtime.sourceDescriptor == nil && descriptorHost.outputsStarted == 0 && descriptorHost.failures == 0)
        descriptorEngine.duringDescriptor = nil
        descriptorHost.start(configuration: cfg)
        precondition(descriptorEngine.starts == 1 && descriptorHost.outputsStarted == 1)
        descriptorHost.stopOnQueue()
    }
    // A source that explicitly owns different authentication can start without
    // MFi, but the original provider and both transmitter modes remain gated.
    for mode in 0...2 {
        precondition(ReceiverAppHost.requiresIdentity(mode: mode, receiverRequiresIdentity: true))
        precondition(ReceiverAppHost.requiresIdentity(mode: mode, receiverRequiresIdentity: false) == (mode != 0))
    }
    let noIdentity = ReplacementEngine()
    noIdentity.requiresAccessoryIdentity = false
    let authHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(noIdentity) }, requiresAccessoryIdentity: false)
    authHost.queue.sync {
        authHost.start(configuration: cfg, identity: nil)
        precondition(noIdentity.starts == 1 && authHost.outputsStarted == 1 && authHost.failures == 0)
        let connection = NWConnection()
        noIdentity.connection?(connection)
        precondition(noIdentity.receivedIdentity == false && authHost.sessionManager.connectionCount == 1)
        authHost.stopOnQueue()
        precondition(noIdentity.stops == 1 && authHost.runtime.sourceDescriptor == nil)
    }
    let required = ReplacementEngine()
    let requiredHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(required) })
    requiredHost.queue.sync {
        requiredHost.start(configuration: cfg, identity: nil)
        precondition(required.starts == 0 && requiredHost.outputsStarted == 0 && requiredHost.failures == 1)
    }
    let mismatch = ReplacementEngine()
    let mismatchHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(mismatch) }, requiresAccessoryIdentity: false)
    mismatchHost.queue.sync {
        mismatchHost.start(configuration: cfg, identity: nil)
        precondition(mismatch.starts == 0 && mismatch.stops == 1 && mismatchHost.outputsStarted == 0 && mismatchHost.failures == 1)
    }
    print("PASS: explicit replacement auth policy, original required identity, and mismatch rejection")
    // Rejected source must never start outputs, and must release its own
    // resources even though Core did not take ownership.
    let rejected = ReplacementEngine(sdkMajor: 999)
    let rejectedHost = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(rejected) })
    rejectedHost.queue.sync {
        rejectedHost.start(configuration: cfg)
        precondition(rejected.starts == 0 && rejected.stops == 1)
        precondition(rejectedHost.failures == 1 && rejectedHost.outputsStarted == 0 && rejectedHost.runtime.sourceDescriptor == nil)
    }
    var replacementVerified = 0
    replacementHost.onControlVerified = { replacementVerified += 1 }
    replacementHost.queue.sync {
        replacementHost.start(configuration: cfg)
        let old = replacementEngine!, c = NWConnection()
        old.connection?(c)
        old.emit?(CarPlayMediaSession())
        precondition(replacementHost.mediaConfigured == 1 && replacementHost.commands == 1 && replacementHost.milestones == 1)
        old.eof?()
        old.emit?(CarPlayMediaSession())
        precondition(replacementHost.mediaConfigured == 1 && replacementHost.commands == 1 && replacementHost.milestones == 1)
        replacementHost.start(configuration: cfg)
        let new = replacementEngine!, next = NWConnection()
        new.connection?(next)
        old.emit?(CarPlayMediaSession())
        precondition(replacementHost.mediaConfigured == 1 && replacementHost.commands == 1 && replacementHost.milestones == 1)
        new.emit?(CarPlayMediaSession())
        precondition(replacementHost.mediaConfigured == 2 && replacementHost.commands == 2 && replacementHost.milestones == 2)
    }
    // Drain earlier enqueued verification plus the deliberately delayed old
    // callbacks. Only the current source's verification may reach the UI.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(replacementVerified == 1)
    replacementHost.queue.sync {
        let before = replacementHost.retired
        precondition(replacementHost.sessionManager.connectionCount == 1)
        replacementHost.stopOnQueue()
        precondition(replacementHost.retired == before)
        precondition(replacementHost.sessionManager.connectionCount == 0 && replacementHost.sessionManager.sessionValues.isEmpty)
    }
    // EOF without a run restart must suppress a verification already queued to UI.
    replacementHost.queue.sync {
        replacementHost.start(configuration: cfg)
        let engine = replacementEngine!, connection = NWConnection()
        engine.connection?(connection)
        engine.emit?(CarPlayMediaSession())
        engine.eof?()
        precondition(replacementHost.sessionManager.connectionCount == 0)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    precondition(replacementVerified == 1, "retired same-run control verification reached UI")
    // A live provider can synchronously notify terminal while its admitted
    // session is being stopped, without retiring the entire receiver run.
    replacementHost.queue.sync {
        for eager in [false, true] {
            replacementHost.start(configuration: cfg)
            replacementHost.usesKoveVideoLifecycle = eager
            let engine = replacementEngine!, connection = NWConnection()
            engine.connection?(connection)
            let session = engine.session!
            session.onStop = { [weak engine] in engine?.terminal?() }
            let before = replacementHost.retired
            if eager { engine.eof?() } else { engine.terminal?() }
            precondition(session.stops == 1 && replacementHost.retired == before + 1)
            precondition(replacementHost.sessionManager.sessionValues.isEmpty)
            engine.terminal?()
            precondition(session.stops == 1)
        }
        replacementHost.stopOnQueue()
    }
    print("PASS: actual host session teardown rejects synchronous duplicate terminal in both retirement modes")
    print("PASS: synchronous callbacks during provider stop cannot bypass Core ordered retirement")
    print("PASS: rejected source released without output startup; late EOF/replacement callbacks cannot configure media, issue commands or verify the new run")
    // Actual host admission and retirement over the new erased handles, not a
    // second implementation of the session manager or the start branch.
    host.queue.sync {
        host.start(configuration:cfg)
        let active=CarWithinControlListener.last!, first=NWConnection(), excess=NWConnection()
        active.connection(first);active.connection(excess);precondition(excess.cancelled==1)
        first.ready?();first.read?(Data([1]));precondition(host.mediaConfigured==1 && host.commands==1 && host.sessionManager.connectionCount==1)
        first.eof?();precondition(first.cancelled==1 && host.sessionManager.connectionCount==0 && host.sessionManager.sessionValues.count==1)
        first.terminal?();precondition(host.sessionManager.sessionValues.isEmpty)
        host.usesKoveVideoLifecycle=true
        let next=NWConnection();active.connection(next);next.ready?();next.read?(Data([1]));next.eof?()
        precondition(host.sessionManager.sessionValues.isEmpty && next.cancelled==1)
        host.start(configuration:cfg)
        let stale=NWConnection();active.connection(stale);precondition(stale.cancelled==1)
        active.ready(22222);active.failure("retired provider failure")
        precondition(host.listening==2 && host.failures==0)
        precondition(host.outputsStarted==2 && host.runtime.sourceDescriptor?.id=="carwithin")
        host.stopOnQueue();precondition(host.runtime.sourceDescriptor==nil)
    }
    print("PASS: actual NativeReceiver start/attach with real Core admission, reference handles, both retirement modes, stale listener rejection and replacement")
    print("PASS: actual AppHost factory selects and retires a replacement projection engine without CarWithin-specific changes")
    print("PASS: actual coarse adapter preflight, advertisement/port, session flags, control callback/response/EOF/terminal, stale suppression and non-advertised restart (recording platform endpoints only)")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);name='DerPlayIntegrationContracts';ext='dylib' if sys.platform=='darwin' else 'so'
 sdk=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
 subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*map(str,sdk)],check=True)
 core='DerPlayCore';files=sorted((root/'Modules'/core/'Sources'/core).glob('*.swift'))
 subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',core,'-emit-module-path',str(p/(core+'.swiftmodule')),'-o',str(p/f'lib{core}.{ext}'),'-I',tmp,'-L',tmp,'-l'+name,*map(str,files)],check=True)
 source=(root/'Engines/CarWithin/Source/CarWithinEngine.swift').read_text().replace('import Network\n','').replace('#if DERPLAY_NATIVE_LINKED\ninternal import DerPlayCarWithinTransport\n#else\nimport DerPlayCarWithinTransport\n#endif\n','')
 (p/'Ports.swift').write_text((root/'App/DerPlay/Adapters/ReceiverProjectionSource.swift').read_text().replace('import Network\n','').replace('import AVFoundation\n',''))
 (p/'Engine.swift').write_text(source);(p/'Test.swift').write_text(fixture.replace('// ACTUAL_SELECTION',actual_selection).replace('// ACTUAL_START',actual_start))
 subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+name,'-l'+core,str(p/'Ports.swift'),str(p/'Engine.swift'),str(root/'App/DerPlay/Adapters/ReceiverAppHost.swift'),str(root/'Engines/CarWithin/Adapter/CarWithinHostFactory.swift'),str(root/'Engines/CarWithin/Adapter/CarWithinProviderEntry.swift'),str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)

 # The local concrete provider and both host adapters are absent. Only an independent replacement fixture is present.
 absent=fixture[:fixture.index('enum Failure:Error')] + fixture[fixture.index('struct Policy:ProjectionAudioPolicy'):fixture.index('@main struct Test')] + r'''
public struct AccessoryIdentity {}
public final class AVAudioPCMBuffer {}
public enum VideoCodec { case h264, h265 }
func CWL(_ s:String,_ a:[String]=[])->String { s }
@main struct Absent {
 static func main() {
    precondition(ReceiverAppHost.makeReceiver().sourceFactory == nil)
    let host=ReceiverAppHost.makeReceiver(includeCarWithin:true)
    precondition(host.sourceFactory == nil)
    let replacement = ReplacementEngine()
    replacement.requiresAccessoryIdentity = false
    let injected = ReceiverAppHost.makeReceiver(sourceFactory: { _, _ in ReceiverProjectionSource(replacement) }, requiresAccessoryIdentity: false)
    precondition(injected.sourceFactory != nil)
    for mode in 0...2 {
        precondition(ReceiverAppHost.supportsProjection(mode: mode, hasLocalSource: host.sourceFactory != nil) == (mode == 2))
        precondition(ReceiverAppHost.supportsProjection(mode: mode, hasLocalSource: injected.sourceFactory != nil))
    }
    print("PASS: local receiver modes follow the injected source; remote iPad client remains independent")
    host.queue.sync {host.start(configuration:.init());precondition(host.failures==1 && host.outputsStarted==0 && host.runtime.sourceDescriptor==nil)}
    injected.queue.sync {
        injected.start(configuration:.init(), identity: nil)
        precondition(injected.failures==0 && injected.outputsStarted==1 && injected.listening==1)
        precondition(injected.runtime.sourceDescriptor?.id=="replacement" && replacement.starts==1)
        let connection=NWConnection(); replacement.connection?(connection)
        precondition(injected.sessionManager.connectionCount==1 && replacement.session != nil && replacement.receivedIdentity == false)
        injected.stopOnQueue()
        precondition(injected.runtime.sourceDescriptor==nil && replacement.stops==1 && connection.cancelled==1)
    }
    print("PASS: local source-excluded AppHost selects none by default and admits, starts and retires an explicitly injected replacement engine (platform recording fixture)")
 }
}
'''
 (p/'Absent.swift').write_text(absent.replace('// ACTUAL_SELECTION',actual_selection).replace('// ACTUAL_START',actual_start))
 subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-D','DERPLAY_EXCLUDE_LOCAL_ENGINE','-I',tmp,'-L',tmp,'-l'+name,'-l'+core,str(p/'Ports.swift'),str(root/'App/DerPlay/Adapters/ReceiverAppHost.swift'),str(p/'Absent.swift'),'-o',str(p/'absent')],check=True)
 subprocess.run([str(p/'absent')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)
