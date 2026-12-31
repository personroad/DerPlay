#!/usr/bin/env python3
"""Compile actual media route plan, SDK adapters and BMS storage against fixtures.

The source adapter uses the real upstream AnnexB/VideoCodec parser. Output
transports are recorders, not actual dashboards, and Apple frameworks are not
part of this test. Run Xcode/vehicle regression separately.
"""
from pathlib import Path
import os, re, subprocess, sys, tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'App'
receiver = (APP/'Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
start = receiver.index('    private func makeProjectionRouter(')
end = receiver.index('    private func configureMedia(', start)
route = receiver[start:end].replace('private func makeProjectionRouter', 'func makeProjectionRouter', 1)
start = receiver.index('        source.connect(to: media, accepting:', end)
end = receiver.index('\n    }',start)
media_acceptance = receiver[start:end]

a = receiver.index('    private func configureExternalProjection(')
b = receiver.index('    private func handleCarPlayCommand(', a)
map_route = receiver[a:b].replace('private func configureExternalProjection', 'func configureExternalProjection', 1)
provider = (ROOT/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
router_source = provider[provider.index('final class BrowserScreenRouter {'):]
bms = (APP/'ANTBMSClient.swift').read_text()
bms_storage = bms[bms.index('    private var vehicleData ='):bms.index('    var onChange:')]
bms_fresh = bms[bms.index('    var freshReading:'):bms.index('    init(defaults:')]
bms_saved = bms[bms.index('    var savedID:'):bms.index('    private static let supportedServices')]
bms_selection = bms[bms.index('    var selectedID:'):bms.index('    var presentation:')]
# This fixture tests preference migration only, not the Apple GATT delegate.
bms_init = bms[bms.index('    init(defaults:'):bms.index('    deinit {')]
start_gatt = bms_init.index('    private func configureGATT() {')
end_gatt = bms_init.index('    @discardableResult', start_gatt)
bms_init = (bms_init[:start_gatt] + bms_init[end_gatt:]).replace('        configureGATT()\n', '')
bms_persist = bms[bms.index('    private func persist('):bms.index('    @discardableResult\n    func confirmSelection()')].replace('private func persist', 'func persist', 1)

fixture = r'''
import Foundation
import DerPlayCore
import DerPlayIntegrationContracts

// Platform-only stand-ins; compile the actual host port below.
public final class AVAudioPCMBuffer {}
public final class AVAudioFormat {}
public final class NWConnection {}
public struct AccessoryIdentity {}
final class CarPlayMediaSession: ReceiverSecondaryDisplayMedia {
    var router: BrowserScreenRouter?; var resumeMain: (()->Void)?
    var showingExternalMap: Bool { router?.showingMap == true }
    var externalMapEnabled: Bool { router != nil }
    var externalVideoSourceID: UUID? { router?.sourceID }
    var onExternalVideoSourceState: ((UUID,Bool)->Void)?
    func enableExternalMap(output: @escaping (Data,VideoCodec,Bool,Bool)->Void, resumeMain: @escaping ()->Void) {
        router=BrowserScreenRouter(output:output, sourceState:{ [weak self] id, active in self?.onExternalVideoSourceState?(id,active) }); self.resumeMain=resumeMain
    }
    func requestMapKeyFrame() {}
    func endMap(){if router?.endMap() == true {resumeMain?()}}

    var onVideo: ((Data, VideoCodec) -> Void)?
    let videoSourceID: UUID? = UUID()
    var videoSourceActive=false;var hasEventChannel=false
    var onLog:((String)->Void)?;var onBrowserAudio:((Int,AVAudioPCMBuffer,UInt64)->Void)?
    var onVideoSourceState:((UUID,Bool)->Void)?;var onStartupMilestone:((ProjectionStartupMilestone)->Void)?
    func requestKeyFrame()->Bool{false};func sendPixelContacts(_ c:[ProjectionPixelContact]){};func sendControl(_ c:ProjectionControlCommand){};func sendPlayback(_ a:ProjectionPlaybackAction){};func setNightMode(_ n:Bool){}
}
struct MotorcycleProfile: Equatable {
    enum Transport { case kove800XEY, kove24, easyConn, kove450RRH264, other }
    var transport: Transport
    var usesGenericEasyConnMedia = false
    static let cfmoto800MTX = MotorcycleProfile(transport: .easyConn)
}
enum ZeehoProfile { case zeeho62, other }
enum CfmotoProfile { case sixInch, fiveInch }
struct DeclaredProtocolOutput { enum Engine { case declaredJPEGV1 }; let engine: Engine }
struct ReceiverConfiguration {
    var videoOutputPort: Int?
    var externalMapEnabled = false
    var zeehoAddress: String?
    var zeehoProfile: ZeehoProfile = .other
    var ninebotAddress: String?
    var motorcycleProfile: MotorcycleProfile?
    var cfmotoProfile: CfmotoProfile?
    var eylinkProfile: Int?
    var tailingAddress: String?
    var declaredProtocolOutput: DeclaredProtocolOutput?
    var tailingSevenAddress: String?
    var zxmotoAddress: String?
    var carLifeEnabled = false
    var carLinkHeadUnitAddress: String?
    var carLinkRelayAddress: String?
}
struct Delivery: Equatable { let id: String; let data: Data; let codec: VideoCodec; let keyframe: Bool? }
final class Recorder { var events: [Delivery] = []; var rangeEvents: [String] = [] }
class RecordedOutput {
    let id: String; let recorder: Recorder
    init(_ id: String, _ recorder: Recorder) { self.id = id; self.recorder = recorder }
}
final class KeyframeOutput: RecordedOutput {
    func append(_ data: Data, codec: VideoCodec, keyframe: Bool, nalRanges: [Range<Int>]? = nil) {
        if let nalRanges { precondition(nalRanges == (try! AnnexB.unitRanges(in: data))); recorder.rangeEvents.append(id) }
        recorder.events.append(.init(id: id, data: data, codec: codec, keyframe: keyframe))
    }
}
final class PlainOutput: RecordedOutput {
    func append(_ data: Data, codec: VideoCodec, isCurrent: @escaping () -> Bool, nalRanges: [Range<Int>]? = nil) {
        if isCurrent() { append(data, codec: codec, nalRanges: nalRanges) }
    }
    func append(_ data: Data, codec: VideoCodec, nalRanges: [Range<Int>]? = nil) {
        if let nalRanges { precondition(nalRanges == (try! AnnexB.unitRanges(in: data))); recorder.rangeEvents.append(id) }
        recorder.events.append(.init(id: id, data: data, codec: codec, keyframe: nil))
    }
}
final class NativeReceiver {
    let runtime = DerPlayRuntime<NWConnection,MediaFixtureState,MediaFixtureProvider,String,MediaFixtureResources>(maximumConnections: 2,
        outputs: OutputLifecycle(resources: MediaFixtureResources(), startupOrder: [], shutdownOrder: [], shutdownActions: [:]))
    var generation: UUID { runtime.generation }
    func retire() { runtime.stop(cancelListener:{ _ in },resetBeforeOutputs:{},resetAfterOutputs:{},cancelConnection:{ _ in },stopSession:{ _ in }) }
    let recorder = Recorder()
    var receivedBrowserVideo = false
    var instrumentRecovery = InstrumentRecoveryState()
    var onFirstBrowserVideo: (() -> Void)?
    var onFirstInstrumentVideo: (() -> Void)?
    let koveVideoSource = ProjectionSourceLease()
    // Each output instance has its own identity and one shared ordered event recorder.
// ACTUAL_OUTPUT_RECORDERS
// ACTUAL_ROUTE
}
// Compile the actual media acceptance closure against the real Core registry.
// Native video callback delivery remains on the receiver owner queue.
final class MediaFixtureState { var media: (any ReceiverMediaSession)? }
final class MediaFixtureProvider: DerPlayProvider {
    let descriptor = ProviderDescriptor(id: "fixture", version: "1", sdkMajor: 1, capabilities: [.projectionSource])
}
final class MediaFixtureResources {}
final class MediaRetirementHost {
    typealias SessionState = MediaFixtureState
    final class Browser {
        var switches:[Bool]=[]; var retired:[UUID]=[]; var active:UUID?
        func switchBrowserScreen(codec:VideoCodec,map:Bool,sourceID:UUID?){switches.append(map);active=sourceID}
        func retireExternalPicture(sourceID:UUID){if active==sourceID {retired.append(sourceID);active=nil}}
    }
    let videoOutput=Browser(); var keys=0
    func log(_ s:String){}
    func requestKeyFrameOnQueue(reason:String){keys+=1}
// MAP_ROUTE

    let runtime = DerPlayRuntime<NWConnection,MediaFixtureState,MediaFixtureProvider,String,MediaFixtureResources>(maximumConnections: 2,
        outputs: OutputLifecycle(resources: MediaFixtureResources(), startupOrder: [], shutdownOrder: [], shutdownActions: [:]))
    var sessionManager: SessionManager<NWConnection,MediaFixtureState> { runtime.sessions }
    var usesKoveVideoLifecycle = false
    func connect(_ media: CarPlayMediaSession, state: MediaFixtureState, sessionID: UUID, source: ReceiverVideoSourceAdapter) {
        let previewRun = runtime.generation
// ACTUAL_MEDIA_ACCEPTANCE
    }
}
final class BMSStorageFixture {
    var selectedID: UUID?
// ACTUAL_BMS_STORAGE
// ACTUAL_BMS_FRESH
    func receive(_ value: ANTBMSSample?) { sample = value }
}
final class BMSSelectionFixture: NSObject {
    struct Selection { let id: UUID; let name: String; let family: BMSFamily }
    private var pendingSelection: Selection?
    private let foregroundNotification: Notification.Name
    private let isForeground: () -> Bool
    private let selectionStore: VehicleSelectionStore
    var sample: ANTBMSSample?
    enum Phase { case needsFamily }
    func update(_ message: String, phase: Phase) {}
// ACTUAL_BMS_SAVED
// ACTUAL_BMS_SELECTION
// ACTUAL_BMS_INIT
// ACTUAL_BMS_PERSIST
}
// MAP_ROUTER
@main struct Main {
    static func main() {
        let data = Data([0,0,0,1,0x65,0x42])
        let hevc = Data([0,0,0,1,0x26,0x01,0x42])
        let delta = Data([0,0,0,1,0x41,0x42])
        let sourceMedia = CarPlayMediaSession(), source = ReceiverVideoSourceAdapter()
        var accepted = true, frames: [ProjectionVideoFrame] = []
        source.onFrame = { frames.append($0) }
        source.connect(to: sourceMedia, accepting: { accepted })
        sourceMedia.onVideo?(data, .h264); sourceMedia.onVideo?(hevc, .h265); sourceMedia.onVideo?(delta, .h264)
        accepted = false; sourceMedia.onVideo?(data, .h264)
        precondition(frames.count == 3 && frames.map(\.data) == [data, hevc, delta])
        precondition(frames.map(\.codec) == [.h264,.hevc,.h264] && frames.map(\.isKeyFrame) == [true,true,false])
        precondition(frames.allSatisfy { $0.presentationTimeNanoseconds == nil })
        // The borrowed NAL ranges must respect a non-zero Data.startIndex and
        // preserve the legacy all-or-nothing keyframe result for malformed AUs.
        let offset = Data([0xff,0xff] + Array(data)).dropFirst(2)
        let malformed = Data([0,0,0,1,0x65,0,0,0,1])
        let checkMedia = CarPlayMediaSession(), checkSource = ReceiverVideoSourceAdapter()
        var checked: [ProjectionVideoFrame] = []
        checkSource.onFrame = { checked.append($0) }
        checkSource.connect(to: checkMedia)
        checkMedia.onVideo?(offset, .h264); checkMedia.onVideo?(malformed, .h264)
        precondition(checked.count == 2 && checked[0].data == data && checked[0].isKeyFrame)
        precondition(checked[1].data == malformed && !checked[1].isKeyFrame && checked[1].annexBUnitRanges == nil)
        precondition(checked[0].annexBUnitRanges == (try! AnnexB.unitRanges(in: offset)))


        // Actual provider selection and actual host's generation/identity gate through Core.
        let mapHost=MediaRetirementHost(), mapState=MediaFixtureState(), mapMedia=CarPlayMediaSession()
        let (mapTicket,_)=mapHost.sessionManager.admitControl(connection:NWConnection(),retirement:.onTransportEnd,makeSession:{mapState})!
        mapState.media=mapMedia
        let mapRoute=MediaRouter(); var external:[ProjectionVideoFrame]=[]
        mapRoute.register(id:"external"){external.append($0)}
        var mapConfig=ReceiverConfiguration(); mapConfig.videoOutputPort=1234
        precondition(!mapHost.configureExternalProjection(mapMedia,state:mapState,sessionID:mapTicket.id,configuration:mapConfig,projectionFrames:mapRoute,previewRun:mapHost.runtime.generation))
        let externalLease=ProjectionSourceLease()
        mapMedia.onExternalVideoSourceState={id,active in
            if active { _ = externalLease.begin(id) } else { _ = externalLease.end(id) }
        }
        mapConfig.externalMapEnabled=true
        precondition(mapHost.configureExternalProjection(mapMedia,state:mapState,sessionID:mapTicket.id,configuration:mapConfig,projectionFrames:mapRoute,previewRun:mapHost.runtime.generation))
        let params=Data([0,0,0,1,0x67,0x42,0,0,0,1,0x68,0x11])
        let mapParams=Data([0,0,0,1,0x67,0x43,0,0,0,1,0x68,0x12])
        let mapRouter=mapMedia.router!
        mapRouter.receive(params,codec:.h264,map:false); mapRouter.receive(data,codec:.h264,map:false)
        let mainID=mapMedia.outputVideoSourceID!
        precondition(externalLease.accepts(mainID))
        mapRouter.receive(delta,codec:.h264,map:true); mapRouter.receive(mapParams,codec:.h264,map:true)
        precondition(external.count==1 && external[0].data==params+data)
        mapRouter.receive(data,codec:.h264,map:true); mapRouter.receive(delta,codec:.h264,map:false)
        precondition(external.count==2 && external[1].data==mapParams+data && mapMedia.showingExternalMap)
        let mapID=mapMedia.outputVideoSourceID!
        precondition(mapID != mainID && !externalLease.accepts(mainID) && externalLease.accepts(mapID))
        mapRouter.endMain()
        precondition(externalLease.accepts(mapID))
        mapRouter.receive(delta,codec:.h264,map:true)
        precondition(external.count==3)
        mapMedia.endMap()
        precondition(!externalLease.accepts(mapID) && mapMedia.outputVideoSourceID == nil)
        precondition(mapHost.videoOutput.retired == [mainID,mapID] && mapHost.videoOutput.active == nil)
        mapRouter.receive(params,codec:.h264,map:false); mapRouter.receive(delta,codec:.h264,map:false); mapRouter.receive(data,codec:.h264,map:false)
        precondition(external.count==4 && external[3].data==params+data && mapHost.keys==1 && mapHost.videoOutput.switches==[false,true,false])
        mapState.media=CarPlayMediaSession(); mapRouter.receive(delta,codec:.h264,map:false)
        precondition(external.count==4)
        precondition(externalLease.accepts(mapMedia.outputVideoSourceID) && mapMedia.outputVideoSourceID != mainID)
        let restoredID=mapMedia.outputVideoSourceID!
        // A full control retirement removes the session first; its current picture still needs cleanup.
        mapHost.sessionManager.retire(id:mapTicket.id)
        mapRouter.endMain()
        precondition(mapHost.videoOutput.retired == [mainID,mapID,restoredID] && mapHost.videoOutput.active == nil)
        print("PASS: host retires browser picture on screen and full session end before replacement; existing KOVE lease callback preserved")
        // Bind the actual KOVE route plan to the real Core lease, not a permissive mock.
        let koveHost = NativeReceiver(), koveMedia = CarPlayMediaSession()
        var koveConfig = ReceiverConfiguration()
        koveConfig.motorcycleProfile = .init(transport: .kove450RRH264)
        let koveRoute = koveHost.makeProjectionRouter(configuration:koveConfig,media:koveMedia, isMediaCurrent: { true })
        koveMedia.enableExternalMap(output:{ data, codec, _, changed in
            koveRoute.publish(ProjectionVideoFrame(data:data,codec:codec == .h264 ? .h264 : .hevc,presentationTimeNanoseconds:nil,isKeyFrame:changed))
        },resumeMain:{})
        koveMedia.onExternalVideoSourceState={id,active in
            if active { _ = koveHost.koveVideoSource.begin(id) } else { _ = koveHost.koveVideoSource.end(id) }
        }
        let koveRouter = koveMedia.router!
        koveRouter.receive(params,codec:.h264,map:false);koveRouter.receive(data,codec:.h264,map:false)
        let primaryID=koveMedia.outputVideoSourceID!
        koveRouter.receive(mapParams,codec:.h264,map:true);koveRouter.receive(data,codec:.h264,map:true)
        let secondaryID=koveMedia.outputVideoSourceID!
        precondition(!koveHost.koveVideoSource.accepts(primaryID) && koveHost.koveVideoSource.accepts(secondaryID))
        koveRouter.endMain();koveRouter.receive(delta,codec:.h264,map:true)
        precondition(koveHost.recorder.events.filter{$0.id=="motorcycle"}.map(\.data)==[params+data,mapParams+data,delta])
        koveMedia.endMap();koveRoute.publish(frames[0])
        precondition(koveHost.recorder.events.filter{$0.id=="motorcycle"}.count==3)
        koveRouter.receive(params,codec:.h264,map:false);koveRouter.receive(data,codec:.h264,map:false)
        precondition(koveHost.recorder.events.filter{$0.id=="motorcycle"}.map(\.data)==[params+data,mapParams+data,delta,params+data])
        print("PASS: actual KOVE route uses selected external picture lease; primary disconnect does not stop the map; fallback gets a fresh lease")
        print("PASS: actual dual-screen parameter sets, IDR-gated switching, main fallback, Core route and superseded media isolation")
        // A retired session or superseded media object must not feed any
        // output while the same runtime generation remains active.
        for eager in [false, true] {
            let host = MediaRetirementHost(); host.usesKoveVideoLifecycle = eager
            let connection = NWConnection(), state = MediaFixtureState()
            let (ticket, _) = host.sessionManager.admitControl(connection: connection,
                retirement: eager ? .onReadEnd : .onTransportEnd, makeSession: { state })!
            let oldMedia = CarPlayMediaSession(), newMedia = CarPlayMediaSession()
            let oldSource = ReceiverVideoSourceAdapter(), newSource = ReceiverVideoSourceAdapter()
            var delivered: [UInt8] = []
            oldSource.onFrame = { _ in delivered.append(1) }; newSource.onFrame = { _ in delivered.append(2) }
            state.media = oldMedia; host.connect(oldMedia,state:state,sessionID:ticket.id,source:oldSource)
            oldMedia.onVideo?(data,.h264)
            state.media = newMedia; host.connect(newMedia,state:state,sessionID:ticket.id,source:newSource)
            oldMedia.onVideo?(data,.h264); newMedia.onVideo?(data,.h264)
            precondition(delivered == [1,2], "superseded media must be rejected")
            host.sessionManager.finishControlRead(ticket, connection: connection, session: state,
                retireVerification: { _ in }, stop: { _,_ in }, cancel: { _ in })
            // Legacy keeps its media alive until terminal, eager does not.
            newMedia.onVideo?(data,.h264)
            precondition(delivered == (eager ? [1,2] : [1,2,2]))
            host.sessionManager.finishControlTransport(ticket, connection: connection, session: state,
                retireVerification: { _ in }, stop: { _,_ in })
            let count = delivered.count
            newMedia.onVideo?(data,.h264)
            precondition(delivered.count == count, "retired session must not feed output in same run")
        }
        print("PASS: actual video acceptance rejects superseded/retired media and preserves legacy EOF-to-terminal delivery")

        var config = ReceiverConfiguration()
        config.videoOutputPort = 8080; config.zeehoAddress = "a"; config.zeehoProfile = .zeeho62
        config.ninebotAddress = "a"; config.motorcycleProfile = .init(transport: .kove800XEY)
        config.cfmotoProfile = .sixInch; config.eylinkProfile = 1; config.tailingAddress = "a"
        config.declaredProtocolOutput = .init(engine: .declaredJPEGV1); config.tailingSevenAddress = "a"
        config.zxmotoAddress = "a"; config.carLifeEnabled = true; config.carLinkHeadUnitAddress = "a"; config.carLinkRelayAddress = "a"
        let expected = ["browser","zeeho62","ninebot","kove800XEY","cfmoto62","eylink","tailing","declaredJPEG","tailingSeven","zxmoto","carLife","carLinkDirect","carLinkRelay"]
        let receiver = NativeReceiver(), router = receiver.makeProjectionRouter(configuration: config, media: sourceMedia, isMediaCurrent: { true })
        router.publish(frames[2]); precondition(!receiver.receivedBrowserVideo && receiver.instrumentRecovery.lastVideoAt == nil)
        precondition(receiver.recorder.events.map(\.id) == expected)
        precondition(receiver.recorder.rangeEvents == ["browser","carLife"])
        receiver.recorder.rangeEvents.removeAll()
        precondition(receiver.recorder.events.first(where: { $0.id == "zxmoto" })?.keyframe == false)
        receiver.recorder.events.removeAll()
        router.publish(frames[0]); precondition(receiver.receivedBrowserVideo && receiver.instrumentRecovery.lastVideoAt != nil)
        precondition(receiver.recorder.events.map(\.id) == expected)
        precondition(receiver.recorder.events.allSatisfy { $0.data == data && $0.codec == .h264 && ($0.keyframe == nil || $0.keyframe == true) })
        precondition(receiver.recorder.events.first(where: { $0.id == "zxmoto" })?.keyframe == true)
        precondition(router.outputProviders.count == expected.count && router.outputProviders.allSatisfy { $0.capabilities == [.projectionOutput] })
        receiver.recorder.events.removeAll(); router.publish(frames[1])
        precondition(receiver.recorder.events.allSatisfy { $0.data == hevc && $0.codec == .h265 })
        receiver.retire()
        receiver.recorder.events.removeAll()
        router.publish(frames[0])
        precondition(router.isRetired && router.outputProviders.isEmpty && receiver.recorder.events.isEmpty,
                     "retained actual host route must not deliver after Core retirement")
        receiver.makeProjectionRouter(configuration: config, media: sourceMedia, isMediaCurrent: { true }).publish(frames[0])
        precondition(receiver.recorder.events.map(\.id) == expected)
        // The real host route must pass its session gate to the browser sink.
        // Other recorders intentionally do not model a browser owner queue.
        let gated = NativeReceiver()
        var live = true
        var gatedConfig = ReceiverConfiguration(); gatedConfig.videoOutputPort = 8080
        let gatedRoute = gated.makeProjectionRouter(configuration:gatedConfig,media:sourceMedia,isMediaCurrent:{live})
        gatedRoute.publish(frames[0]); live = false; gatedRoute.publish(frames[0])
        precondition(gated.recorder.events.map(\.id) == ["browser"], "host must pass the session gate into the browser video sink")
        // Notifications already enqueued on main must not report success for a
        // replacement run. A new route still reports its own first keyframe.
        let notifications = NativeReceiver()
        var browserNotices=0, instrumentNotices=0
        notifications.onFirstBrowserVideo={browserNotices+=1}
        notifications.onFirstInstrumentVideo={instrumentNotices+=1}
        notifications.makeProjectionRouter(configuration:config,media:sourceMedia, isMediaCurrent: { true }).publish(frames[0])
        notifications.retire();notifications.receivedBrowserVideo=false;notifications.instrumentRecovery.reset()
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(browserNotices==0 && instrumentNotices==0)
        notifications.makeProjectionRouter(configuration:config,media:sourceMedia, isMediaCurrent: { true }).publish(frames[0])
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(browserNotices==1 && instrumentNotices==1)
        let generic = NativeReceiver(); var genericConfig = ReceiverConfiguration()
        genericConfig.motorcycleProfile = .init(transport: .easyConn, usesGenericEasyConnMedia: true)
        generic.makeProjectionRouter(configuration: genericConfig, media: sourceMedia, isMediaCurrent:{true}).publish(frames[0])
        precondition(generic.recorder.rangeEvents == ["motorcyclePXC"])
        let dedicated = NativeReceiver(); genericConfig.motorcycleProfile = .init(transport: .easyConn)
        dedicated.makeProjectionRouter(configuration: genericConfig, media: sourceMedia, isMediaCurrent:{true}).publish(frames[0])
        precondition(dedicated.recorder.rangeEvents.isEmpty && dedicated.recorder.events.count == 1)
        print("PASS shared NAL ranges reach only generic external sinks; dedicated/CarLink original route unchanged")
        let disabled = NativeReceiver()
        let disabledRoute = disabled.makeProjectionRouter(configuration: .init(), media: sourceMedia, isMediaCurrent: { true })
        disabledRoute.publish(frames[0])
        precondition(disabled.recorder.events.isEmpty && disabledRoute.outputProviders.isEmpty && !disabled.receivedBrowserVideo, "disabled browser must not receive media")
        for (transport, name) in [(MotorcycleProfile.Transport.kove24,"kove24"),(.easyConn,"motorcyclePXC"),(.other,"motorcycle"),(.kove450RRH264,"motorcycle")] {
            let owner = NativeReceiver(); var single = ReceiverConfiguration()
            single.motorcycleProfile = .init(transport: transport); single.zeehoProfile = .other; single.zeehoAddress = "a"; single.cfmotoProfile = .fiveInch
            let plan = owner.makeProjectionRouter(configuration: single, media: sourceMedia, isMediaCurrent: { true })
            if transport == .kove450RRH264 {
                plan.publish(frames[0]); precondition(owner.recorder.events.map(\.id) == ["zeeho","cfmoto5"])
                owner.recorder.events.removeAll(); _ = owner.koveVideoSource.begin(sourceMedia.videoSourceID!)
            }
            plan.publish(frames[0]); precondition(owner.recorder.events.map(\.id) == ["zeeho",name,"cfmoto5"])
        }
        // A route owns only weak references to its host, and a source adapter owns no engine.
        var retainedRouter: MediaRouter?
        weak var weakHost: NativeReceiver?
        do { let host = NativeReceiver(); weakHost = host; retainedRouter = host.makeProjectionRouter(configuration: config, media: sourceMedia, isMediaCurrent: { true }) }
        precondition(weakHost == nil); retainedRouter?.publish(frames[0])
        let bms = BMSStorageFixture()
        let a = UUID(), b = UUID()
        bms.selectedID = a
        var reading = ANTBMSReading(voltage: 72.5, current: 8, power: 580, stateOfCharge: 85,
                                    stateOfHealth: 99, stateCode: 1, capacityAh: 30, remainingAh: 25,
                                    cells: [4.1, nil, 4.09], temperatures: [24, nil], mosTemperature: 26,
                                    protectionBits: 0, warningBits: 0)
        reading.extraDetails = ["native": "retained"]
        let now = ProcessInfo.processInfo.systemUptime
        let sample = ANTBMSSample(reading: reading, uptime: now)
        bms.receive(sample)
        precondition(bms.sample == sample && bms.freshReading == reading)
        bms.receive(.init(reading: reading, uptime: now + 0.01))
        precondition(bms.sample?.reading == reading)
        bms.receive(nil)
        bms.receive(.init(reading: reading, uptime: now - 6))
        precondition(bms.sample?.reading == reading && bms.freshReading == nil)
        bms.receive(nil); bms.selectedID = b
        precondition(bms.sample == nil && bms.freshReading == nil)
        bms.receive(sample); precondition(bms.sample == sample)
        bms.receive(nil); bms.selectedID = a
        precondition(bms.sample == nil)
        let suite = "DerPlay.BMSSelectionFixture.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let yy = UUID(), ant = UUID()
        defaults.set(yy.uuidString.lowercased(), forKey: "experimentalYYBMSPeripheral")
        defaults.set("YY legacy", forKey: "experimentalYYBMSName")
        defaults.set(true, forKey: "experimentalYYBMSEnabled")
        let migrated = BMSSelectionFixture(defaults: defaults, foregroundNotification: .init("FixtureForeground"), isForeground: { true })
        precondition(migrated.savedID == yy && migrated.savedName == "YY legacy" && migrated.savedFamily == .yanyang)
        precondition(defaults.string(forKey: "antBMSPeripheral") == yy.uuidString.lowercased())
        precondition(defaults.bool(forKey: "antBMSEnabled") && !defaults.bool(forKey: "experimentalYYBMSEnabled"))
        migrated.persist(.init(id: ant, name: "ANT device", family: .ant))
        let restored = BMSSelectionFixture(defaults: defaults, foregroundNotification: .init("FixtureForeground"), isForeground: { true })
        precondition(restored.savedID == ant && restored.savedFamily == .ant)
        precondition(restored.rememberedFamily(for: yy) == .yanyang)
        defaults.set("unsupported-family", forKey: "bmsFamily." + ant.uuidString)
        let invalid = BMSSelectionFixture(defaults: defaults, foregroundNotification: .init("FixtureForeground"), isForeground: { true })
        precondition(invalid.savedID == nil && invalid.savedName == "未选择")
        precondition(invalid.rememberedFamily(for: yy) == .yanyang)
        print("PASS: actual BMS selection persistence, one-time YY migration, unsupported selection clearing and unrelated profiles")
        print("PASS: actual BMS sample storage and freshness accessors preserve native readings, expiry and selection reset")
        print("PASS: actual source adapter, actual route plan, ordered output dispatch, registered capabilities, both codecs, disabled routes, retired first-video notifications and Kove source lease")
    }
}
'''

# Mirror real production append signatures instead of giving every recorder
# both overloads (which previously hid an actual Apple compilation failure).
output_sources = {
    'videoOutput': ('VideoOutputServer', 'browser'),
    'zeeho62': ('Zeeho62Legacy', 'zeeho62'), 'zeeho': ('ZeehoOutput', 'zeeho'),
    'ninebot': ('NinebotOutput', 'ninebot'), 'motorcycle': ('MotorcycleOutput', 'motorcycle'),
    'kove800XEY': ('Kove800XEYOutput', 'kove800XEY'), 'kove24': ('Kove24Output', 'kove24'),
    'motorcyclePXC': ('CfmotoOutput', 'motorcyclePXC'), 'cfmoto62': ('CfmotoOutput', 'cfmoto62'),
    'cfmoto5': ('CfmotoOutput', 'cfmoto5'), 'eylink': ('EylinkOutput', 'eylink'),
    'tailing': ('TailingOutput', 'tailing'), 'declaredJPEG': ('DeclaredJPEGOutput', 'declaredJPEG'),
    'tailingSeven': ('TailingSevenOutput', 'tailingSeven'), 'zxmoto': ('ZxMotoOutput', 'zxmoto'),
    'carLife': ('CarLifeOutput', 'carLife'), 'carLinkDirect': ('CarLinkDirect', 'carLinkDirect'),
    'carLink': ('CarLinkRelay', 'carLinkRelay'),
}
def source_path(name):
    relative = {'VideoOutputServer': 'DerPlay/Outputs/Browser/VideoOutputServer.swift',
                'CfmotoOutput': 'Protocols/EasyConn/EasyConnVideoOutput.swift',
                'CarLifeOutput': 'Protocols/CarLife/CarLifeOutput.swift',
                'CarLinkDirect': 'Protocols/CarLink/CarLinkDirect.swift',
                'CarLinkRelay': 'Protocols/CarLink/CarLinkRelay.swift'}
    return APP / relative.get(name, name + '.swift')
recorders = []
for property_name, (file_name, output_id) in output_sources.items():
    if property_name == 'videoOutput':
        assert 'func append(_ accessUnit: Data, codec: VideoCodec, isCurrent:' in source_path(file_name).read_text()
        recorders.append(f'    lazy var {property_name} = PlainOutput("{output_id}", recorder)')
        continue
    signatures = set(re.findall(r'func append\(_ \w+: Data, codec: VideoCodec(, keyframe: Bool)?(?:, nalRanges: \[Range<Int>\]\? = nil)?\)\s*\{',
                                source_path(file_name).read_text()))
    assert len(signatures) == 1, (file_name, signatures)
    recorder_type = 'KeyframeOutput' if signatures == {', keyframe: Bool'} else 'PlainOutput'
    recorders.append(f'    lazy var {property_name} = {recorder_type}("{output_id}", recorder)')
fixture = fixture.replace('// ACTUAL_OUTPUT_RECORDERS', '\n'.join(recorders))

with tempfile.TemporaryDirectory() as temp:
    path = Path(temp)
    env = dict(os.environ, LD_LIBRARY_PATH=temp, DYLD_LIBRARY_PATH=temp)
    ext = 'dylib' if sys.platform == 'darwin' else 'so'
    def module(name, extra):
        files = sorted((ROOT/'Modules'/name/'Sources'/name).glob('*.swift'))
        subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-emit-library','-emit-module','-module-name',name,
                        '-emit-module-path',str(path/f'{name}.swiftmodule'), '-o',str(path/f'lib{name}.{ext}'),
                        *extra,*map(str,files)],check=True)
    module('DerPlayIntegrationContracts',[])
    module('DerPlayCore',['-I',temp,'-L',temp,'-lDerPlayIntegrationContracts'])
    (path/'Main.swift').write_text(fixture.replace('// MAP_ROUTER',router_source).replace('// MAP_ROUTE',map_route).replace('// ACTUAL_MEDIA_ACCEPTANCE',media_acceptance).replace('// ACTUAL_ROUTE',route).replace('// ACTUAL_BMS_STORAGE',bms_storage).replace('// ACTUAL_BMS_FRESH',bms_fresh).replace('// ACTUAL_BMS_SAVED',bms_saved).replace('// ACTUAL_BMS_SELECTION',bms_selection).replace('// ACTUAL_BMS_INIT',bms_init).replace('// ACTUAL_BMS_PERSIST',bms_persist))
    sources = [ROOT/'Sources/DerPlayProtocolCore'/name for name in ['Binary.swift','Localization.swift','AnnexB.swift','VideoCodec.swift','BMSFamily.swift','ANTBMSProtocol.swift']]
    (path/'Ports.swift').write_text((APP/'DerPlay/Adapters/ReceiverProjectionSource.swift').read_text().replace('import Network\n','').replace('import AVFoundation\n',''))
    sources.append(path/'Ports.swift')
    sources += [APP/'DerPlay/Adapters'/name for name in ['ReceiverVideoSourceAdapter.swift','DerPlayVideoOutputAdapter.swift','ProjectionVideoDiagnostics.swift']]
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-D','DEBUG','-I',temp,'-L',temp,'-lDerPlayCore','-lDerPlayIntegrationContracts',
                    *map(str,sources),str(path/'Main.swift'),'-o',str(path/'smoke')],check=True)
    subprocess.run([str(path/'smoke')],env=env,check=True)
