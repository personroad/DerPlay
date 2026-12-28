#!/usr/bin/env python3
"""Linux/macOS pure-source fixture: actual profile, menu enum and PXC capture parser.
No UIKit, sockets, hardware encoder or real instrument is exercised.
--record-baseline reads the supplied pre-extension source tree, never the current tree.
"""
import argparse, json, subprocess, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
REFERENCE = ROOT / 'Tools/Reference/derplay-r40-motorcycle-profiles.json'
BUILD50 = ROOT / 'Tools/Reference/derplay-build50-profiles.json'

def extract(text, begin, end):
    i = text.index(begin)
    return text[i:text.index(end, i)].strip()

def run(root, validate):
    app = root / 'App'
    # Historical source snapshot recording keeps its original paths. Runtime always uses current paths.
    def source(current, historical):
        p = app/current
        if not p.is_file() and root.resolve() != ROOT.resolve(): p = app/historical
        return p
    pxc = source('Protocols/EasyConn/PxcConnection.swift','PxcConnection.swift').read_text()
    cfmoto = source('Protocols/EasyConn/EasyConnVideoOutput.swift','CfmotoOutput.swift').read_text()
    controller = source('DerPlay/UI/ReceiverViewController.swift','ReceiverViewController.swift').read_text()
    menu = extract(controller, '    private enum HeadUnitOutput: Int {', '    private let vehiclePresetStore =' if root.resolve() == ROOT.resolve() else '    private var airPlayStreamID:')
    variant = (extract(pxc, '    enum Variant:', '    private enum Port')
               if '    enum Variant:' in pxc else 'typealias Variant = PxcSessionVariant\ntypealias MediaSize = ProjectionVideoFormat')
    capture = extract(pxc, '    struct CaptureConfiguration', '    func start() throws')
    profile = extract(cfmoto, 'struct CfmotoProfile:', '/// Direct compressed-frame path')
    stubs = '''import Foundation
    enum NinebotOutput { enum Mode { case fiveInch, sevenInch, fourThreeInch } }
    enum TailingDisplayProfile { case tailing43, zeeho62, zeehoSEPlus, zeehoAE2, zeehoAE4i, zeehoAE5i, zeehoAE3 }
    struct InstrumentFrameSize { let width: Int; let height: Int }
    '''
    signature = '''
    static func menuSnapshot() -> [[String]] {
        HeadUnitOutput.menuOrder.map { mode in
            [String(mode.rawValue), String(describing: mode), mode.title,
             mode.motorcycleProfile?.rawValue ?? "", String(mode.usesInstrumentWiFi)]
        }
    }
    }
    func signature(_ profile: MotorcycleProfile) -> [String] {
        let p = profile.pxcProfile
        return [profile.rawValue, profile.title, profile.menuTitle, String(describing: profile.transport),
            String(profile.width), String(profile.height), String(profile.fps), profile.defaultAddress,
            String(profile.usesEryaPorts), String(profile.byteCatBLE), profile.detail, profile.instructions,
            String(p.width), String(p.height), String(p.fps), String(p.bitrate), p.label,
            String(p.discoversEasyConn), String(describing: p.pxcVariant), String(p.acknowledgesChannelAuth),
            String(p.acknowledgesInstrumentLog), String(p.requiresFreshVideoAfterCodecFailure), p.packageOverride ?? "",
            String(profile.autoStartPxcProfile != nil)]
    }
    '''
    checks = '''
    func verify() throws {
        let standard = MotorcycleProfile.easyConnGeneric, legacy = MotorcycleProfile.easyConnGenericLegacy
        let auto = MotorcycleProfile.easyConnGenericAuto
        precondition(auto.isExperimental && auto.isGenericEasyConn && auto.pxcProfile.automaticBikeProfile && auto.pxcProfile.pxcVariant == .easyConnLegacy)
        precondition(auto.autoStartPxcProfile == nil && auto.pxcProfile.fps == 30 && auto.pxcProfile.bitrate == 6_000_000)
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.automaticBikeProfile } == [standard, auto, MotorcycleProfile.automotiveEasyConn])
        precondition(standard.isExperimental && legacy.isExperimental && standard.transport == .easyConn && legacy.transport == .easyConn)
        precondition(standard.rawValue != legacy.rawValue && standard.defaultAddress.isEmpty && legacy.defaultAddress.isEmpty)
        precondition(standard.pxcProfile.pxcVariant == .standard && legacy.pxcProfile.pxcVariant == .easyConnLegacy)
        precondition(standard.pxcProfile.discoversEasyConn && legacy.pxcProfile.discoversEasyConn)
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.usesEasyConnCore } == [standard, legacy, auto, MotorcycleProfile.automotiveEasyConn])
        for namedLegacy in [MotorcycleProfile.benelli552X2024Test2, .benelli552X2025, .benelli552X2026] {
            precondition(!namedLegacy.pxcProfile.usesEasyConnCore && namedLegacy.pxcProfile.pxcVariant == .easyConnLegacy)
        }
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.legacyCaptureCanvas != nil } == [.benelli552X2025])
        precondition(MotorcycleProfile.benelli552X2025.pxcProfile.legacyCaptureCanvas == ProjectionCanvas(width: 800, height: 368))
        precondition(standard.autoStartPxcProfile == nil && legacy.autoStartPxcProfile == nil)
        precondition(legacy.pxcProfile.fps == 30 && legacy.pxcProfile.bitrate == 6_000_000 && legacy.pxcProfile.genericMediaPolicy(peerFPS: 60) == nil)
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.negotiatedFPSLimit != nil } == [standard, MotorcycleProfile.automotiveEasyConn])
        var cases = 0
        for limit in [30, 60, 0, 999] {
            var p = standard.pxcProfile; p.negotiatedFPSLimit = limit
            for raw in -5...70 {
                let policy = p.genericMediaPolicy(peerFPS: raw)!
                precondition(policy.fps == min(limit == 60 ? 60 : 30, max(1, raw)))
                precondition(policy.bitrate == max(1_000_000, min(6_000_000, policy.fps * 100_000)))
                cases += 1
            }
        }
        for canvas in EasyConnGenericCanvas.allCases {
            let size = canvas.dimensions
            precondition(size.width >= 320 && size.height >= 320 && size.width % 2 == 0 && size.height % 2 == 0)
            precondition(EasyConnGenericCanvas(rawValue: canvas.rawValue) == canvas)
        }
        precondition(Set(EasyConnGenericCanvas.allCases.map(\\.title)).count == 7)
        let suiteName = "DerPlay.EasyConnCanvasFixture.\\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let initialAuto = EasyConnGenericCanvas.autoMatch.resolvedDimensions(ssid: "bike-wifi", defaults: defaults)
        precondition(initialAuto.width == 800 && initialAuto.height == 480)
        EasyConnGenericCanvasMemory.save(width: 1072, height: 2336, ssid: " bike-wifi ", defaults: defaults)
        let learnedAuto = EasyConnGenericCanvas.autoMatch.resolvedDimensions(ssid: "bike-wifi", defaults: defaults)
        precondition(learnedAuto.width == 1072 && learnedAuto.height == 2336)
        let otherSSID = EasyConnGenericCanvas.autoMatch.resolvedDimensions(ssid: "another-bike", defaults: defaults)
        precondition(otherSSID.width == 800 && otherSSID.height == 480)
        EasyConnGenericCanvasMemory.save(width: 5000, height: 2336, ssid: "bike-wifi", defaults: defaults)
        let stillLearned = EasyConnGenericCanvasMemory.learned(ssid: "bike-wifi", defaults: defaults)!
        precondition(stillLearned.width == 1072 && stillLearned.height == 2336)
        let moto: [(MotorcycleProfile, Int, Int)] = [(.cfmoto450MT,800,384),(.cfmoto450NK,800,400),(.cfmoto675NK,800,400),(.cfmoto800NKAdvanced,720,712)]
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.usesAdvancedEasyConnProfile } == [.cfmoto800NKAdvanced])
        precondition(MotorcycleProfile.allCases.filter { $0.motoplayInitialCanvas != nil } == moto.map { $0.0 })
        for (p,w,h) in moto {
            precondition(p.isExperimental && p.transport == .easyConn && p.autoStartPxcProfile == nil)
            precondition(p.width == w && p.height == h && p.pxcProfile.pxcVariant == .easyConnLegacy)
            precondition(p.pxcProfile.fps == 30 && p.pxcProfile.bitrate == 6_000_000 && p.pxcProfile.legacyCaptureCanvas == nil)
            precondition(p.motoplaySourceCanvas(ssid: "")!.width == w)
            p.rememberMotoplayCanvas(width:w,height:h+8,ssid:"near",defaults:defaults)
            precondition(p.motoplaySourceCanvas(ssid:"near",defaults:defaults)!.height == h)
            p.rememberMotoplayCanvas(width:960,height:640,ssid:"bike-A",defaults:defaults)
            precondition(p.motoplaySourceCanvas(ssid:"bike-A",defaults:defaults)!.width == 960)
            precondition(p.motoplaySourceCanvas(ssid:"bike-B",defaults:defaults)!.width == w)
            for (badW,badH) in [(319,640),(961,640),(2000,640),(960,641)] {
                p.rememberMotoplayCanvas(width:badW,height:badH,ssid:"bike-A",defaults:defaults)
                precondition(p.motoplaySourceCanvas(ssid:"bike-A",defaults:defaults)!.width == 960 && p.motoplaySourceCanvas(ssid:"bike-A",defaults:defaults)!.height == 640)
            }
            p.rememberMotoplayCanvas(width:960,height:640,ssid:"",defaults:defaults)
            precondition(defaults.object(forKey:"motoplayCanvas." + p.rawValue + ".") == nil)
            p.rememberMotoplayCanvas(width:w,height:h,ssid:"shared",defaults:defaults)
        }
        for (p,w,h) in moto { precondition(p.motoplaySourceCanvas(ssid:"shared",defaults:defaults)!.width == w && p.motoplaySourceCanvas(ssid:"shared",defaults:defaults)!.height == h) }
        precondition(MotorcycleProfile.benelli552X2025.motoplaySourceCanvas(ssid:"bike-A",defaults:defaults) == nil)
        FileHandle.standardError.write(Data("PASS: four experimental MotoPlay profiles, learned canvas validation and per-profile/SSID isolation\\n".utf8))
        func body(_ width: UInt16, _ height: UInt16, _ fps: UInt32) -> Data {
            var data = Data(); data.appendLE(width); data.appendLE(height); data.appendLE(fps); data.appendLE(UInt32(2)); return data
        }
        for (w,h) in [(800,480),(1024,515),(480,720),(1920,1080),(240,240)] {
            for rate: UInt32 in [0,1,24,25,30,45,60,61,UInt32.max] {
                let capture = try PxcConnection.captureConfiguration(body(UInt16(w),UInt16(h),rate))
                precondition(capture.size.width == w && capture.size.height == h + h % 2)
                precondition(capture.size.fps == ((1...60).contains(rate) ? Int(rate) : 30))
                precondition(capture.encoder == 2 && capture.replyPayload.count == 9)
                cases += 1
            }
        }
        let storr = try PxcConnection.captureConfiguration(body(480,638,30), variant: .storr500)
        precondition(storr.size.width == 480 && storr.size.height == 624)
        let heartbeat = try PxcConnection.captureConfiguration(body(800,386,30), variant: .standardHeartbeat)
        precondition(heartbeat.size.width == 800 && heartbeat.size.height == 386)
        precondition(MotorcycleProfile.wuyangNWF150.pxcProfile.pxcVariant == .ns150gx25)
        precondition(MotorcycleProfile.storr500.pxcProfile.pxcVariant == .storr500)
        precondition(MotorcycleProfile.vogeDS625X.pxcProfile.pxcVariant == .qj600RS)
        cases += 5
        for bad in [body(239,480,30),body(1921,480,30),body(800,1081,30),Data([1,2,3])] {
            do { _ = try PxcConnection.captureConfiguration(bad); preconditionFailure("invalid dimensions accepted") }
            catch { cases += 1 }
        }
        let car = MotorcycleProfile.automotiveEasyConn
        precondition(car.isExperimental && car.isAutomotiveEasyConn && !car.isGenericEasyConn && car.autoStartPxcProfile == nil)
        precondition(car.pxcProfile.automotiveAdapter == nil && car.pxcProfile.negotiatedFPSLimit == 30 && car.pxcProfile.usesExperimentalDiscovery)
        precondition(car.pxcProfile.usesEasyConnCore && car.pxcProfile.automaticBikeProfile && car.pxcProfile.discoversEasyConn)
        precondition(MotorcycleProfile.allCases.filter { $0.pxcProfile.automotiveAdapter != nil }.isEmpty)
        var automotiveCases = 0
        for canvas in AutomotiveEasyConnAdapter.Canvas.allCases {
            let size = canvas.dimensions
            if canvas == .experimental4032 {
                precondition(size.width == 4032 && size.height == 752 && canvas.sourceFPS(preferred: 60) == 30)
            } else {
                precondition((320...3840).contains(size.width) && (320...3840).contains(size.height))
            }
            precondition(size.width % 2 == 0 && size.height % 2 == 0 && size.width * size.height <= 3840 * 2160)
            precondition(AutomotiveEasyConnAdapter.Canvas(rawValue: canvas.rawValue) == canvas)
            automotiveCases += 1
        }
        for (w,h) in [(2016,756),(4032,756),(4096,720),(1920,1080),(3840,2160),(720,1280),(1072,2336),(4096,2024),(240,240),(2017,755)] {
            for limit in [30,60,0,999] {
                let adapter = AutomotiveEasyConnAdapter(maxFPS: limit)
                for rate: UInt32 in [0,1,25,30,45,60,61,UInt32.max] {
                    let capture = try PxcConnection.captureConfiguration(body(UInt16(w),UInt16(h),rate), automotiveAdapter: adapter)
                    let policy = adapter.mediaPolicy(width: capture.size.width, height: capture.size.height, peerFPS: capture.size.fps)
                    precondition(capture.size.width == w & ~1 && capture.size.height == h + h % 2)
                    precondition(capture.replyPayload.count == 9 && capture.encoder == 2)
                    precondition(policy.fps == min(limit == 60 ? 60 : 30, capture.size.fps))
                    precondition((1_000_000...10_000_000).contains(policy.bitrate))
                    automotiveCases += 1
                }
            }
        }
        precondition(AutomotiveEasyConnAdapter.allowsOutput(width: 1072, height: 2336), "logged portrait PXC canvas must be accepted")
        precondition(AutomotiveEasyConnAdapter().mediaPolicy(width: 1072, height: 2336, peerFPS: 30).bitrate >= 1_000_000)
        for (w,h) in [(239,720),(4097,720),(4096,4096),(3840,2161),(720,4097)] {
            do { _ = try PxcConnection.captureConfiguration(body(UInt16(w),UInt16(h),30), automotiveAdapter: .init()); preconditionFailure("invalid auto size accepted") }
            catch { automotiveCases += 1 }
        }
        for (w,h) in [(2016,756),(4032,756),(720,1280)] {
            do { _ = try PxcConnection.captureConfiguration(body(UInt16(w),UInt16(h),30)); preconditionFailure("old limits changed") }
            catch { automotiveCases += 1 }
        }
        precondition(AutomotiveEasyConnAdapter().mediaPolicy(width: 2016, height: 756, peerFPS: 30).bitrate == 8_000_000)
        var referenceCases = 0
        func eventBody(_ phase: UInt16, _ slot: UInt16 = 0, _ key: UInt16 = 0, extended: Bool = false) -> Data {
            var b = Data(); for field: UInt16 in [phase, 100, 200, slot, key] { b.appendLE(field) }
            if extended { b.append(Data(repeating: 0, count: 8)) }; return b
        }
        let ford = AutomotiveEasyConnAdapter(maxFPS: 60, handshake: .fordPlain)
        for type: UInt16 in [0,1,2,3,4,5,256,UInt16.max] {
            for extended in [false,true] {
                let packet = eventBody(type, extended: extended)
                let fordPhase: AutomotiveEasyConnAdapter.TouchEvent.Phase? = extended ? nil : [0:.down,1:.up,2:.move,3:.up][type & 0xff]
                let mediaPhase: AutomotiveEasyConnAdapter.TouchEvent.Phase? = [1:.up,2:.down,3:.move][type]
                precondition(ford.parseTouch(packet, channel: .business)?.phase == fordPhase)
                precondition(ford.parseTouch(packet, channel: .media)?.phase == mediaPhase)
                referenceCases += 2
            }
        }
        precondition(ford.parseTouch(eventBody(2,1), channel: .business)?.slot == 1)
        precondition(ford.parseTouch(eventBody(2,17), channel: .media)?.slot == 17)
        precondition(ford.parseTouch(eventBody(2,0,1042), channel: .business) == nil)
        for size in 0...24 {
            let frame = Data(eventBody(2,17,0x9876,extended: true).prefix(size)) + Data(repeating: 0x55, count: max(0,size-18))
            precondition((ford.parseTouch(frame, channel: .media) != nil) == (size >= 8))
            referenceCases += 1
        }
        let keys = AutomotiveEasyConnAdapter()
        precondition(keys.mediaKeyAction(eventBody(4,0,1042)) == "home")
        precondition(keys.mediaKeyAction(eventBody(4,0,1044,extended: true)) == "back")
        precondition(keys.mediaKeyAction(eventBody(2,0,1042)) == nil)
        precondition(keys.mediaKeyAction(eventBody(4,0,1043)) == nil)
        precondition(ford.mediaKeyAction(eventBody(4,0,1042)) == "home")
        let center = AutomotiveEasyConnAdapter.normalizedTouch(x: 2016, y: 378, outputWidth: 4032, outputHeight: 756, sourceWidth: 1280, sourceHeight: 720)!
        precondition(abs(center.0 - 0.5) < 0.002 && abs(center.1 - 0.5) < 0.002)
        let portraitCenter = AutomotiveEasyConnAdapter.normalizedTouch(x: 536, y: 1168,
            outputWidth: 1072, outputHeight: 2336, sourceWidth: 800, sourceHeight: 480)!
        precondition(abs(portraitCenter.0 - 0.5) < 0.01 && abs(portraitCenter.1 - 0.5) < 0.01)
        precondition(AutomotiveEasyConnAdapter.normalizedTouch(x: 536, y: 200,
            outputWidth: 1072, outputHeight: 2336, sourceWidth: 800, sourceHeight: 480) == nil)
        precondition(AutomotiveEasyConnAdapter.normalizedTouch(x: 5, y: 378, outputWidth: 4032, outputHeight: 756, sourceWidth: 1280, sourceHeight: 720) == nil)
        precondition(AutomotiveEasyConnAdapter.normalizedTouch(x: 5, y: 0, outputWidth: 800, outputHeight: 800, sourceWidth: 800, sourceHeight: 400) == nil)
        precondition(AutomotiveEasyConnAdapter.normalizedTouch(x: 5, y: 0, outputWidth: 0, outputHeight: 800, sourceWidth: 800, sourceHeight: 400) == nil)
        referenceCases += 2
        for (rate,expected): (UInt32, Int?) in [(0,nil),(500_000,500_000),(8_000_000,8_000_000),(10_000_000,10_000_000),(50_000_000,50_000_000),(100_000_001,nil)] {
            var config = body(2016,756,60); config.append(Data(repeating: 0,count: 8)); config.appendLE(rate); config.append(Data(repeating: 0,count: 8))
            precondition(AutomotiveEasyConnAdapter.peerBitrate(config) == expected)
            precondition(FordPlainProtocol.isOrdinaryCapture(config) == (rate <= 100_000_000))
            let capture = try PxcConnection.captureConfiguration(config, automotiveAdapter: ford)
            precondition(capture.peerBitrate == expected && capture.replyPayload.count == 8)
            let old = try PxcConnection.captureConfiguration(body(800,480,30)); precondition(old.peerBitrate == nil)
            let policy = ford.mediaPolicy(width: 2016,height: 756,peerFPS: 60,peerBitrate: expected)
            precondition(policy.bitrate == (expected.map { max(1_000_000,min(10_000_000,$0)) } ?? 10_000_000))
            config[29] = 1
            let extended = try PxcConnection.captureConfiguration(config, automotiveAdapter: ford)
            precondition(extended.replyPayload.count == 9 && extended.replyPayload.last == 0)
            config[28] = 1; precondition(!FordPlainProtocol.isOrdinaryCapture(config))
            referenceCases += 7
        }
        let reply = FordPlainProtocol.clientInfo(package: "com.derplay.app")
        precondition(reply["phoneType"] as? String == "iPhone" && reply["packageName"] as? String == "com.derplay.app" && reply["pubkey"] == nil && reply["encryptedHUID"] == nil)
        referenceCases += 1
        var newCases = 0
        for encoder: UInt32 in [0,1,2,3,4,UInt32.max] {
            var cfg = body(1280,720,30)
            cfg.replaceSubrange(8..<12, with: withUnsafeBytes(of: encoder.littleEndian) { Data($0) })
            let ordinary = try PxcConnection.captureConfiguration(cfg)
            precondition(ordinary.encoder == (encoder == 0 ? 2 : encoder))
            let car = try? PxcConnection.captureConfiguration(cfg, automotiveAdapter: AutomotiveEasyConnAdapter())
            precondition((car != nil) == (encoder == 0 || encoder == 2))
            newCases += 1
        }
        for (raw, valid) in [(#"{"code":4161,"type":2}"#, true), (#"{"code":true,"type":2}"#, false), (#"{"code":2.5,"type":2}"#, false), (#"{"code":2147483648,"type":2}"#, false), (#"{"code":1}"#, false), ("[]", false)] {
            precondition((FordPlainProtocol.buttonDiagnostic(Data(raw.utf8)) != nil) == valid)
            newCases += 1
        }
        // Automotive-only bounded decode queue: lost inter-frame references
        // invalidate older queued work and require a fresh IDR before resuming.
        var gateCases = 0
        for capacity in 0...10 {
            for key in [false, true] {
                var gate = AutomotiveEasyConnAdapter.InputGate()
                let a = gate.admit(queued: capacity, keyframe: key, now: 0)
                precondition(a.accept == (capacity < 6) && a.requestKeyframe == (capacity >= 6))
                precondition(a.generation == (capacity >= 6 ? 1 : 0) && !a.resetDecoder)
                gateCases += 1
            }
        }
        for cycle in 1...50 {
            var gate = AutomotiveEasyConnAdapter.InputGate()
            let t = Double(cycle)
            let old = gate.admit(queued: 0, keyframe: true, now: t)
            let loss = gate.admit(queued: 6, keyframe: false, now: t)
            precondition(!loss.accept && loss.requestKeyframe && old.generation != loss.generation)
            let lostIDR = gate.admit(queued: 6, keyframe: true, now: t + 0.25)
            precondition(!lostIDR.accept && !lostIDR.requestKeyframe && gate.waiting)
            let retry = gate.admit(queued: 0, keyframe: false, now: t + 0.5)
            precondition(!retry.accept && retry.requestKeyframe && retry.generation == loss.generation)
            let recovered = gate.admit(queued: 0, keyframe: true, now: t + 0.51)
            precondition(recovered.accept && recovered.resetDecoder && !gate.waiting)
            let next = gate.admit(queued: 1, keyframe: false, now: t + 0.52)
            precondition(next.accept && !next.resetDecoder && next.generation == recovered.generation)
            let repeatLoss = gate.admit(queued: 6, keyframe: true, now: t + 0.53)
            precondition(!repeatLoss.accept && repeatLoss.requestKeyframe && repeatLoss.generation == recovered.generation + 1)
            gateCases += 6
        }
        FileHandle.standardError.write(Data("PASS: automotive decode queue admission/recovery \\(gateCases)\\n".utf8))
        let allowed: [Int32: String] = [4160:"play",4163:"pause",4161:"next",4162:"previous",4167:"playPause",4224:"back",4359:"select",4353:"knobPrevious",4354:"knobNext",4144:"siri"]
        for code: Int32 in [4160,4161,4162,4163,4167,4176,4177,4128,4144,4224,4353,4354,4355,4356,4357,4358,4359,-1] {
            for type: Int32 in [0,1,2,3,4,5] {
                precondition(FordPlainProtocol.buttonAction(code:code,type:type) == (type == 2 ? allowed[code] : nil))
                newCases += 1
            }
        }
        FileHandle.standardError.write(Data("PASS: automotive-only codec and button diagnostic checks \\(newCases)\\n".utf8))
        FileHandle.standardError.write(Data("PASS: retired adapter wire compatibility, touch phases, aspect mapping, bitrate, identity checks \\(referenceCases)\\n".utf8))

        FileHandle.standardError.write(Data("PASS: automotive media policy, wide capture bounds, source canvas and isolation checks \\(automotiveCases)\\n".utf8))
        FileHandle.standardError.write(Data("PASS: \\(cases) pure media policy/parser checks, 7 canvas choices, explicit protocol separation\\n".utf8))
    }
    ''' if validate else ''
    # In Swift 5 mode the fixture's main is synchronous. Production networking is not mocked as successful.
    entry = '''
    @main struct Main {
        static func main() throws {
            ''' + ('try verify()' if validate else '') + '''
            let result = ["menu": MenuFixture.menuSnapshot(), "profiles": MotorcycleProfile.allCases.map(signature)]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
            print(String(decoding: data, as: UTF8.self))
        }
    }
    '''
    with tempfile.TemporaryDirectory() as td:
        temp = Path(td)
        src = temp/'Fixture.swift'
        src.write_text(stubs+'\nenum PxcConnection {\n'+variant+'\n'+capture+'\n}\n'+profile+'\nstruct MenuFixture {\n'+menu+'\n'+signature+checks+entry)
        adapter = ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift'
        ford_protocol = ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift'
        profile_catalog = ROOT/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/DerPlayVehicleProfileCatalog.swift'
        canvas_catalog = ROOT/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift'
        sdk = ROOT/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift'
        extra = [str(path) for path in [adapter, ford_protocol, profile_catalog, canvas_catalog, sdk] if path.exists()]
        if 'typealias Variant = PxcSessionVariant' in variant:
            extra.append(str(adapter.parent/'PxcSessionPolicies.swift'))
        named_profiles = app/'VehicleProfiles/EasyConnVehicleProfiles.swift'
        if root.resolve() == ROOT.resolve(): assert named_profiles.is_file()
        if named_profiles.is_file(): extra.append(str(named_profiles))
        subprocess.run(['swiftc','-swift-version','5',str(src),str(source('VehicleProfiles/MotorcycleProfile.swift','MotorcycleProfile.swift')),*extra,str(app/'TailingProtocol.swift'),str(root/'Sources/DerPlayProtocolCore/Localization.swift'),'-o',str(temp/'test')],check=True)
        return json.loads(subprocess.check_output([str(temp/'test')],text=True))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--record-baseline',type=Path)
    a=parser.parse_args()
    if a.record_baseline:
        baseline = run(a.record_baseline,False)
        assert len(baseline['menu']) == 64 and all('easyConnGeneric' not in row[1] for row in baseline['menu'])
        REFERENCE.write_text(json.dumps(baseline,ensure_ascii=False,indent=2)+'\n')
        print('Recorded R40 baseline:',len(baseline['menu']),len(baseline['profiles']))
    current=run(ROOT,True)
    baseline=json.loads(REFERENCE.read_text())
    # User approved retirement of three DerPlay-only motorcycle experiment entries.
    # Compare every original row by stable ID, except explicitly retired outgoing video mode.
    original = baseline['menu']
    original_by_mode = {row[1]: row for row in original}
    expected = [original_by_mode[mode] for mode in ['browser','carLinkDirect','carLife']]
    expected += [['206','automotiveEasyConn','亿连','automotiveEasyConn','true']]
    expected += [row for row in original if row[1] not in {'browser','airPlay','carLinkDirect','carLife'}]
    new_rows = [["68","wuyangNWF150","五羊本田 NWF150 智能扶手版（实验）","wuyangNWF150","true"], ["69","storr500","高金 STORR500 铁甲蛹（实验）","storr500","true"], ["70","vogeDS625X","无极 DS625X（2026 款）（实验）","vogeDS625X","true"], ["64","cfmoto450MT","春风 450MT（实验）","cfmoto450MT","true"], ["65","cfmoto450NK","春风 450NK（实验）","cfmoto450NK","true"], ["66","cfmoto675NK","春风 675NK（实验）","cfmoto675NK","true"], ["67","cfmoto800NKAdvanced","春风 800NK Advanced（实验）","cfmoto800NKAdvanced","true"]]
    assert current['menu'] == expected + new_rows, 'unapproved change in stable IDs, titles, order or routing'
    build50=json.loads(BUILD50.read_text())
    for row in build50:
        if row[0] in ('cfmoto500SR', 'zontes368G'):
            assert row[18] == 'standard'
            row[18] = 'standardHeartbeat'
        if row[0] == 'benelli552X2025':
            # Explicit pinned upstream raster correction only: do not rewrite historical references.
            assert row[5] == row[13] == '480'
            row[5] = row[13] = '368'
    new_profiles = {row[0]: row for row in current['profiles'] if row[0] in {r[1] for r in new_rows}}
    assert {key: row[4:6] for key, row in new_profiles.items()} == {'wuyangNWF150':['600','726'],'storr500':['480','624'],'vogeDS625X':['800','480'],'cfmoto450MT':['800','384'],'cfmoto450NK':['800','400'],'cfmoto675NK':['800','400'],'cfmoto800NKAdvanced':['720','712']},new_profiles
    # Build158 task 3 intentionally changes user-visible profile copy to DerPlay.
    # Keep the historical fixture strict for identity, transport, geometry,
    # codec and protocol fields while allowing approved copy-only changes.
    technical_fields = (0, 3, 4, 5, 6, 7, 8, 9, 12, 13, 14, 15, 17, 18, 19, 20, 21, 22, 23)
    current_profiles = [row for row in current['profiles'][:-1] if row[0] not in new_profiles]
    assert len(current_profiles) == len(build50), 'unexpected Build50 profile count change'
    for current_row, historical_row in zip(current_profiles, build50):
        assert [current_row[index] for index in technical_fields] == [historical_row[index] for index in technical_fields], \
            f'unapproved Build50 technical profile change for {current_row[0]}'
    assert current['profiles'][-1][0] == 'automotiveEasyConn'
    print('PASS: 63 retained upstream mode identities/routing (outgoing AirPlay retired), one unified EasyConn entry; seven new experimental IDs; old profiles unchanged except two explicit heartbeat ports and pinned 2025 raster.')

if __name__=='__main__': main()
