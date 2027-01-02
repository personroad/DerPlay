// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Only the Darwin-dependent configuration is substituted; the actual plist
// builder, upstream DisplayViewArea and R518 Dock enum are compiled unchanged.
struct ReceiverConfiguration {
    var rawFPS: Int? = nil
    enum Codec { case h264, h265 }
    var width = 1920, height = 1080, maxFPS = 30, widthPhysicalMM = 200
    var audioEnabled = false, rightHandDrive = false
    var externalMapEnabled = false
    var usesCarLinkAAC = false
    var nativeMusicSampleRates: [Int]? = nil
    var nativeMusicChannels: Int? = nil
    var stubAACMask: Int? = nil
    func nativeMusicAACMask(rates: [Int]?, channels: Int?) -> Int? { stubAACMask }
    var dockPosition: DerPlayDockPosition = .automatic
    var localProtocolSafeArea: LocalProtocolSafeArea? = nil
    var protocolAreaOverride: DisplayViewArea.ProtocolOverride? = nil
    var name = "DerPlay", deviceID = "00:11:22:33:44:55", oemIconLabel = "DerPlay"
    var oemIconPNG: Data? = nil
    var oemIconPrerendered = true
    var videoCodec: Codec = .h264
    var viewArea = DisplayViewArea.full
}

@main struct DerPlayDockSmoke {
    static func main() throws {
        // White masks, experimental multitone tiles and legacy complete images
        // share the native OEM declaration; check bytes and prerendered flag.
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let assets = root.appendingPathComponent("App/Assets.xcassets")
        for (name, prerendered) in [("CarMask", false), ("ScooterMask", false), ("CarGrayExperiment", false), ("ScooterGrayExperiment", false), ("Night", true), ("ScooterOEM", true), ("Day", true), ("ScooterGrayOEM", true)] {
            let png = try Data(contentsOf: assets.appendingPathComponent("DerPlayVehicle" + name + ".imageset/icon.png"))
            var config = ReceiverConfiguration()
            config.oemIconPNG = png
            config.oemIconPrerendered = prerendered
            let fields = try decode(CarPlayInfoBuilder.build(config))
            let icons = fields["oemIcons"] as! [[String: Any]]
            precondition(icons.count == 1 && icons[0]["imageData"] as? Data == png)
            precondition(icons[0]["prerendered"] as? Bool == prerendered)
            precondition(icons[0]["widthPixels"] as? Int == 120 && icons[0]["heightPixels"] as? Int == 120)
            precondition(fields["oemIconVisible"] as? Bool == true && fields["oemIconLabel"] as? String == "DerPlay")
            var legacy = config; legacy.oemIconPrerendered = true
            var normalized = fields
            var copy = icons; copy[0]["prerendered"] = true; normalized["oemIcons"] = copy
            let oldFields = try decode(CarPlayInfoBuilder.build(legacy))
            precondition(NSDictionary(dictionary: normalized).isEqual(to: oldFields))
        }
        for png in [nil, Data([0, 1, 2])] as [Data?] {
            var config = ReceiverConfiguration(); config.oemIconPNG = png
            let fields = CarPlayInfoBuilder.build(config)
            precondition(fields["oemIcons"] == nil && fields["oemIconVisible"] == nil)
        }
        print("PASS: 8 actual OEM PNG declarations, flag-only wire difference, absent/invalid icon rejection")
        for fps in [24, 25, 30, 48, 50, 59, 60, 90, 120] {
            var config = ReceiverConfiguration()
            config.rawFPS = fps
            let info = try decode(CarPlayInfoBuilder.build(config))
            precondition((info["displays"] as! [[String: Any]])[0]["maxFPS"] as? Int == fps)
            config.rawFPS = nil
            let legacy = try decode(CarPlayInfoBuilder.build(config))
            precondition((legacy["displays"] as! [[String: Any]])[0]["maxFPS"] as? Int == 30)
        }
        print("PASS: nine raw FPS declarations and legacy isolation")
        // H.264 is implicit in the existing baseline profile; do not invent h264Info.
        for codec in [ReceiverConfiguration.Codec.h264, .h265] {
            var config = ReceiverConfiguration()
            config.videoCodec = codec
            let info = try decode(CarPlayInfoBuilder.build(config))
            precondition((info["hevcInfo"] != nil) == (codec == .h265))
            precondition(info["h264Info"] == nil)
        }
        print("PASS: native H.264 baseline and HEVC extension declarations")
        // Scheme A: exercise the real serialized declaration for full requested areas.
        for (w, h) in [(800, 480), (1024, 600), (1280, 720), (1920, 720), (1920, 1080), (2560, 1440), (800, 300), (1281, 721), (4096, 1080), (65535, 65535)] {
            var config = ReceiverConfiguration()
            config.width = w; config.height = h
            let info = try decode(CarPlayInfoBuilder.build(config))
            let display = (info["displays"] as! [[String: Any]])[0]
            let view = (display["viewAreas"] as! [[String: Any]])[0]
            let safe = view["safeArea"] as! [String: Any]
            for region in [display, view, safe] {
                precondition(region["widthPixels"] as? Int == w && region["heightPixels"] as? Int == h)
            }
            for region in [view, safe] {
                precondition(region["originXPixels"] as? Int == 0 && region["originYPixels"] as? Int == 0)
            }
        }
        print("PASS: ten full-raster native display/view/safe declarations")
        var carLinkAudio = ReceiverConfiguration()
        carLinkAudio.audioEnabled = true
        let originalFormats = CarPlayInfoBuilder.build(carLinkAudio)["audioFormats"] as! [[String: Any]]
        let mediaProfiles = originalFormats.filter { $0["type"] as? Int == 102 }
        precondition(mediaProfiles.count == 1, "single buffered media profile")
        precondition(mediaProfiles[0]["audioType"] as? String == "media")
        precondition(mediaProfiles[0]["audioOutputFormats"] as? Int == 0xc00000, "buffered media AAC-LC only")
        precondition(mediaProfiles[0]["audioInputFormats"] == nil, "buffered media output only")
        carLinkAudio.usesCarLinkAAC = true
        let carLinkFormats = CarPlayInfoBuilder.build(carLinkAudio)["audioFormats"] as! [[String: Any]]
        precondition(originalFormats.count == carLinkFormats.count)
        for (original, actual) in zip(originalFormats, carLinkFormats) {
            var expected = original
            if expected["type"] as? Int == 102 {
                expected["audioOutputFormats"] = 0x800000
            }
            precondition(NSDictionary(dictionary: actual).isEqual(NSDictionary(dictionary: expected)), "CarLink AAC profile isolation")
        }
        // Serialize real host declarations, not a copy of the mask function.
        for (rates, pcm, aac) in [([44100], 0x800, 0x400000), ([48000], 0x8000, 0x800000),
                                  ([44100, 48000], 0x8800, 0xc00000), ([96000], 0x8800, 0xc00000)] {
            var audioConfig = ReceiverConfiguration()
            audioConfig.audioEnabled = true
            audioConfig.nativeMusicSampleRates = rates
            let formats = try decode(CarPlayInfoBuilder.build(audioConfig))["audioFormats"] as! [[String: Any]]
            for (original, actual) in zip(originalFormats, formats) {
                var expected = original
                if original["audioType"] as? String == "media" {
                    if original["type"] as? Int == 100 { expected["audioOutputFormats"] = pcm }
                    if original["type"] as? Int == 102 { expected["audioOutputFormats"] = aac }
                }
                precondition(NSDictionary(dictionary: actual).isEqual(NSDictionary(dictionary: expected)), "native music mask isolation")
            }
            audioConfig.usesCarLinkAAC = true
            let protected = try decode(CarPlayInfoBuilder.build(audioConfig))["audioFormats"] as! [[String: Any]]
            precondition(NSArray(array: protected).isEqual(to: carLinkFormats))
            audioConfig.audioEnabled = false
            precondition(CarPlayInfoBuilder.build(audioConfig)["audioFormats"] == nil)
        }
        for (channels, aacMask, pcmMask) in [(1, 0, 0x4400), (2, 0, 0x8800), (2, 0x800000, 0x8800), (2, 0xc00000, 0x8800)] {
            var cfg = ReceiverConfiguration()
            cfg.audioEnabled = true
            cfg.nativeMusicSampleRates = [44100, 48000]
            cfg.nativeMusicChannels = channels
            cfg.stubAACMask = aacMask
            let profiles = try decode(CarPlayInfoBuilder.build(cfg))["audioFormats"] as! [[String: Any]]
            let media = profiles.filter { $0["audioType"] as? String == "media" }
            precondition(media.first { $0["type"] as? Int == 100 }?["audioOutputFormats"] as? Int == pcmMask)
            precondition(media.first { $0["type"] as? Int == 102 }?["audioOutputFormats"] as? Int == (aacMask == 0 ? nil : aacMask))
            let unaffected = profiles.filter { $0["audioType"] as? String != "media" }
            let expected = originalFormats.filter { $0["audioType"] as? String != "media" }.map { entry -> [String: Any] in
                var entry = entry
                if channels == 1 && entry["audioInputFormats"] == nil,
                   let mask = entry["audioOutputFormats"] as? Int {
                    entry["audioOutputFormats"] = (mask & ~0x8800) | ((mask & 0x8800) >> 1)
                }
                return entry
            }
            precondition(NSArray(array: unaffected).isEqual(to: expected))
        }
        print("PASS: PCM mono/stereo and AAC selection; output-only prompt mapping, voice/input profiles unchanged")
        print("PASS: four native music sample-rate declarations, unrelated profiles, CarLink and disabled audio isolation")
        var count = 0
        func check(_ pass: Bool, _ label: String) {
            precondition(pass, label); count += 1
        }
        func decode(_ fields: [String: Any]) throws -> [String: Any] {
            let wire = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            return try PropertyListSerialization.propertyList(from: wire, format: nil) as! [String: Any]
        }
        var config = ReceiverConfiguration()
        let normal = try decode(CarPlayInfoBuilder.build(config))
        config.externalMapEnabled = true
        let alternate = try decode(CarPlayInfoBuilder.build(config))
        let mapDisplays = alternate["displays"] as! [[String: Any]]
        let original = (normal["displays"] as! [[String: Any]])[0]
        check(mapDisplays.count == 2 && NSDictionary(dictionary: mapDisplays[0]).isEqual(to: original), "unchanged primary display")
        check(mapDisplays[1]["type"] as? Int == 111 && mapDisplays[1]["primaryInputDevice"] as? Int == 0 && mapDisplays[1]["features"] as? Int == 0, "secondary no HID")
        check(mapDisplays[1]["uuid"] as? String == "b7e6c5a0-2222-4000-8000-000000000002" && mapDisplays[1]["initialURL"] as? String == "maps:/car/instrumentcluster/map", "secondary declaration")
        check(mapDisplays[1]["widthPixels"] as? Int == config.width && mapDisplays[1]["heightPixels"] as? Int == config.height, "secondary raster")
        config.externalMapEnabled = false
        let sizes = [(1920,1080), (1080,1920), (480,272)]
        for (w,h) in sizes {
            config.width = w; config.height = h
            for margins in [DisplayViewArea.full, DisplayViewArea(left: 30, right: 40, top: 12, bottom: 22)] {
                config.viewArea = margins
                for legacy in [false,true] {
                    config.rightHandDrive = legacy
                    for audio in [false,true] {
                        config.audioEnabled = audio; config.videoCodec = audio ? .h265 : .h264
                        config.dockPosition = .automatic
                        let baseline = try decode(CarPlayInfoBuilder.build(config))
                        #if VERIFY_UPSTREAM
                        let upstream = try decode(UpstreamCarPlayInfo.build(config))
                        check(NSDictionary(dictionary: baseline).isEqual(to: upstream), "automatic identical to upstream")
                        #endif
                        for choice in DerPlayDockPosition.allCases {
                            config.dockPosition = choice
                            var actual = try decode(CarPlayInfoBuilder.build(config))
                            var displays = actual["displays"] as! [[String: Any]]
                            var areas = displays[0]["viewAreas"] as! [[String: Any]]
                            check(areas.count == 1, "upstream single region")
                            check(areas[0]["viewAreaStatusBarEdge"] as? Int == choice.edge, "Dock edge")
                            check(actual["rightHandDrive"] as? Bool == choice.driverSide(legacy: legacy), "driver side")
                            let rect = margins.rect(width: w, height: h)
                            check(areas[0]["widthPixels"] as? Int == rect.width && areas[0]["heightPixels"] as? Int == rect.height, "upstream area size")
                            check(areas[0]["originXPixels"] as? Int == rect.x && areas[0]["originYPixels"] as? Int == rect.y, "upstream origin")
                            check((areas[0]["safeArea"] as? [String: Any])?["drawUIOutsideSafeArea"] as? Bool == true, "upstream safe flag")
                            areas[0].removeValue(forKey: "viewAreaStatusBarEdge")
                            displays[0]["viewAreas"] = areas; actual["displays"] = displays; actual["rightHandDrive"] = legacy
                            check(NSDictionary(dictionary: actual).isEqual(to: baseline), "only Dock edge and driver-side changed")
                        }
                    }
                }
            }
        }
        check(DerPlayDockPosition.automatic.edge == nil && DerPlayDockPosition.bottom.edge == 1 && DerPlayDockPosition.left.edge == 2 && DerPlayDockPosition.right.edge == 2, "R518 edge mapping")
        let suite = "derplay.clean.dock.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        check(DerPlayDockPosition.saved(output: 0, in: defaults) == .automatic, "initial auto")
        for output in [0,4,46,202] {
            for choice in DerPlayDockPosition.allCases {
                choice.save(output: output, in: defaults)
                check(DerPlayDockPosition.saved(output: output, in: defaults) == choice, "roundtrip")
                check(DerPlayDockPosition.saved(output: 999, in: defaults) == .automatic, "scope isolation")
            }
        }
        DerPlayDockPosition.left.save(output: 0, in: defaults)
        DerPlayDockPosition.right.save(output: 4, in: defaults)
        DerPlayDockPosition.automatic.save(output: 0, in: defaults)
        check(defaults.object(forKey: "derplay.dockPosition.0") == nil, "auto clears override")
        check(DerPlayDockPosition.saved(output: 4, in: defaults) == .right, "reset isolated")
        defaults.set("bad", forKey: "derplay.dockPosition.4")
        check(DerPlayDockPosition.saved(output: 4, in: defaults) == .automatic, "invalid fallback")
        print("PASS \(count) Dock serialization and persistence assertions (actual builder, configuration test double)")
        let dockCount = count
        typealias E = LocalPhoneGeometryEvidence
        typealias G = FullscreenSafeAreaGeometry
        let signature = E.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874,
            nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "test")
        let evidence = E(signature: signature, width: 815, height: 402, containerWidth: 874, containerHeight: 402,
            measuredInsets: .init(top: 0, left: 59, bottom: 21, right: 21), measurementDirection: 3)
        let canvas = evidence.canvasRatio(for: signature)
        check(canvas?.width == 437 && canvas?.height == 201, "original screen ratio")
        let expected = evidence.protocolSafeArea(for: signature, rasterWidth: 1748, rasterHeight: 804)!
        check((118...119).contains(expected.x) && expected.width == 1748 - 2 * expected.x && expected.y == 0 && expected.height == 804, "inward rounding and bottom retained")
        for enabled in [false,true] { for local in [false,true] { for full in [false,true] {
            for validEvidence in [false,true] { for validSignature in [false,true] { for matching in [false,true] {
                let result = DerPlayPhysicalSafeAreaPolicy.declaration(enabled: enabled, localOnly: local,
                    viewAreaIsFull: full, evidence: validEvidence ? evidence : nil, signature: validSignature ? signature : nil,
                    width: matching ? 1748 : 1280, height: matching ? 804 : 720)
                check(result == (enabled && local && full && validEvidence && validSignature && matching ? expected : nil), "safe area must fail closed: \(String(describing: result)), \(enabled) \(local) \(full) \(validEvidence) \(validSignature) \(matching)")
            } } }
        } } }
        let changedSignature = E.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874,
            nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "changed")
        check(DerPlayPhysicalSafeAreaPolicy.declaration(enabled: true, localOnly: true, viewAreaIsFull: true,
            evidence: evidence, signature: changedSignature, width: 1748, height: 804) == nil, "OS/screen change invalidates sample")
        var bad = evidence; bad.measurementDirection = 1
        check(DerPlayPhysicalSafeAreaPolicy.declaration(enabled: true, localOnly: true, viewAreaIsFull: true,
            evidence: bad, signature: signature, width: 1748, height: 804) == nil, "portrait sample rejected")
        bad = evidence; bad.measuredInsets = .init(top: 0, left: 500, bottom: 0, right: 10)
        check(DerPlayPhysicalSafeAreaPolicy.declaration(enabled: true, localOnly: true, viewAreaIsFull: true,
            evidence: bad, signature: signature, width: 1748, height: 804) == nil, "impossible symmetric inset rejected")
        config.width = 1748; config.height = 804; config.dockPosition = .automatic
        config.viewArea = .full; config.localProtocolSafeArea = nil
        let baseline = try decode(CarPlayInfoBuilder.build(config))
        config.localProtocolSafeArea = expected
        var actual = try decode(CarPlayInfoBuilder.build(config))
        var displays = actual["displays"] as! [[String: Any]]
        var areas = displays[0]["viewAreas"] as! [[String: Any]]
        let safe = areas[0]["safeArea"] as! [String: Any]
        check(safe["originXPixels"] as? Int == expected.x && safe["originYPixels"] as? Int == expected.y &&
            safe["widthPixels"] as? Int == expected.width && safe["heightPixels"] as? Int == expected.height &&
            safe["drawUIOutsideSafeArea"] as? Bool == true, "real nested safe area")
        check(areas[0]["widthPixels"] as? Int == config.width && areas[0]["heightPixels"] as? Int == config.height, "full video view area retained")
        areas[0]["safeArea"] = ((baseline["displays"] as! [[String: Any]])[0]["viewAreas"] as! [[String: Any]])[0]["safeArea"]
        displays[0]["viewAreas"] = areas; actual["displays"] = displays
        check(NSDictionary(dictionary: actual).isEqual(to: baseline), "only nested safe area changed, HID and other fields unchanged")
        config.viewArea = .init(left: 32, right: 40, top: 12, bottom: 16)
        let withCustom = try decode(CarPlayInfoBuilder.build(config)); config.localProtocolSafeArea = nil
        check(NSDictionary(dictionary: withCustom).isEqual(to: try decode(CarPlayInfoBuilder.build(config))), "custom View Area takes precedence")
        config.viewArea = .full; config.localProtocolSafeArea = .init(x: -1, y: 0, width: 400, height: 400)
        check(NSDictionary(dictionary: try decode(CarPlayInfoBuilder.build(config))).isEqual(to: baseline), "invalid declaration ignored")
        let beforeExplicit = count
        config.width = 1920; config.height = 1080; config.localProtocolSafeArea = nil
        for view in [DisplayViewArea.full, .init(left: 100, right: 200, top: 40, bottom: 60)] {
            config.viewArea = view; config.protocolAreaOverride = nil
            let baseline = try decode(CarPlayInfoBuilder.build(config))
            for draw in [nil, false, true] as [Bool?] {
                for rect in [nil, .init(x: 200, y: 100, width: 1400, height: 800)] as [DisplayViewArea.Rect?] {
                    config.protocolAreaOverride = .init(width: 1920, height: 1080, safeArea: rect, drawOutside: draw)
                    var actual = try decode(CarPlayInfoBuilder.build(config))
                    var displays = actual["displays"] as! [[String: Any]]
                    var areas = displays[0]["viewAreas"] as! [[String: Any]]
                    let safe = areas[0]["safeArea"] as! [String: Any]
                    let expected = rect ?? view.rect(width: 1920, height: 1080)
                    check(safe["originXPixels"] as? Int == expected.x && safe["originYPixels"] as? Int == expected.y && safe["widthPixels"] as? Int == expected.width && safe["heightPixels"] as? Int == expected.height, "explicit nested geometry")
                    check(safe["drawUIOutsideSafeArea"] as? Bool == (draw ?? true), "explicit draw flag")
                    areas[0]["safeArea"] = ((baseline["displays"] as! [[String: Any]])[0]["viewAreas"] as! [[String: Any]])[0]["safeArea"]
                    displays[0]["viewAreas"] = areas; actual["displays"] = displays
                    check(NSDictionary(dictionary: actual).isEqual(to: baseline), "only nested safe dictionary changes; HID unchanged")
                }
            }
            for bad in [DisplayViewArea.ProtocolOverride(width: 1280, height: 720, safeArea: nil, drawOutside: false), .init(width: 1920, height: 1080, safeArea: .init(x: 1900, y: 0, width: 400, height: 400), drawOutside: false)] {
                config.protocolAreaOverride = bad
                check(NSDictionary(dictionary: try decode(CarPlayInfoBuilder.build(config))).isEqual(to: baseline), "invalid or stale override falls back")
            }
        }
        config.protocolAreaOverride = nil
        print("PASS \(count - beforeExplicit) explicit protocol Safe Area/draw assertions (binary plist, unchanged HID)")
        let beforeEvidence = count
        config.width = 1920; config.height = 1080; config.viewArea = .full
        config.widthPhysicalMM = 200
        config.localProtocolSafeArea = nil
        config.protocolAreaOverride = .init(width: 1920, height: 1080, safeArea: .init(x: 480, y: 0, width: 1440, height: 1080), drawOutside: true)
        config.name = "PRIVATE_NAME_SENTINEL"; config.deviceID = "PRIVATE_ID_SENTINEL"
        let body = try PropertyListSerialization.data(fromPropertyList: CarPlayInfoBuilder.build(config), format: .binary, options: 0)
        config.protocolAreaOverride?.sharedWallpaper = true
        let sharedWire = try decode(CarPlayInfoBuilder.build(config))
        check(NSDictionary(dictionary: sharedWire).isEqual(to: try decode(PropertyListSerialization.propertyList(from: body, options: [], format: nil) as! [String: Any])), "local shared intent does not alter wire fields")
        config.protocolAreaOverride?.sharedWallpaper = false
        let evidenceLine = CarPlayInfo.declarationEvidence(body)
        check(evidenceLine == "displayXYWH=0,0,1920,1080 physicalMM=200x113 areas=1 initial=0 viewXYWH=0,0,1920,1080 safeXYWH=480,0,1440,1080 drawOutside=true", "actual serialized shared wallpaper preset evidence")
        check(!evidenceLine.contains("PRIVATE"), "no identifiers in evidence")
        check(CarPlayInfo.declarationEvidence(Data()) == "unavailable", "invalid plist evidence")
        let malformed = try PropertyListSerialization.data(fromPropertyList: ["displays": [["widthPixels": 1920, "heightPixels": 1080, "viewAreas": [], "initialViewArea": 5]]], format: .binary, options: 0)
        check(CarPlayInfo.declarationEvidence(malformed) == "displayXYWH=0,0,1920,1080 physicalMM=unknownxunknown areas=0 initial=unknown", "invalid initial area evidence")
        config.protocolAreaOverride = .init(width: 1920, height: 1080, safeArea: nil, drawOutside: false)
        let noDraw = try PropertyListSerialization.data(fromPropertyList: CarPlayInfoBuilder.build(config), format: .binary, options: 0)
        check(CarPlayInfo.declarationEvidence(noDraw).hasSuffix("drawOutside=false"), "disabled outside drawing evidence")
        config.protocolAreaOverride = nil
        print("PASS \(count - beforeEvidence) serialized geometry evidence assertions")
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let presentation = CGSize(width: 1600, height: 900)
        let raster = CGSize(width: 1440, height: 1080)
        check(G.matchesProtocolRaster(raster, width: 1440, height: 1080), "original raster equality")
        check(!G.matchesCanvasAspect(presentation, width: 1440, height: 1080), "presentation aspect differs from raster")
        check(G.normalizedTouch(CGPoint(x: 400, y: 75), videoSize: presentation, in: bounds) == CGPoint(x: 0.5, y: 0), "presentation top touch matches rendered picture")
        check(G.normalizedTouch(CGPoint(x: 400, y: 525), videoSize: presentation, in: bounds) == CGPoint(x: 0.5, y: 1), "presentation bottom touch matches rendered picture")
        check(G.normalizedTouch(CGPoint(x: 400, y: 300), videoSize: presentation, in: bounds) == CGPoint(x: 0.5, y: 0.5), "center preserved")
        check(G.plan(bounds: CGRect(x: 0, y: 0, width: 874, height: 402), safeAreaInsets: .init(top: 0, left: 59, bottom: 21, right: 21), orientation: .landscape)?.edge == .left, "original measured notch direction")
        print("PASS \(count - dockCount) physical safe-area and presentation-touch assertions")
        let priorCount = count
        let P = DerPlayVideoInteractionPolicy.self
        for declaredPortrait in [false, true] {
            let w = declaredPortrait ? 720 : 1280, h = declaredPortrait ? 1280 : 720
            for (size, expected) in [(CGSize(width: 1920, height: 1080), false), (CGSize(width: 1080, height: 1920), true), (CGSize(width: 100, height: 100), declaredPortrait), (.zero, declaredPortrait), (CGSize(width: CGFloat.nan, height: 1), declaredPortrait)] {
                check(P.videoIsPortrait(presentation: size, declaredWidth: w, declaredHeight: h) == expected, "actual presentation direction with declaration fallback")
            }
            check(P.videoIsPortrait(presentation: nil, declaredWidth: w, declaredHeight: h) == declaredPortrait, "unknown geometry fallback")
        }
        for size in [CGSize(width: 1600, height: 900), CGSize(width: 900, height: 1600), CGSize(width: 800, height: 600)] {
            let picture = G.aspectFitRect(videoSize: size, in: bounds)!
            for x in [picture.minX - 1, picture.minX, picture.midX, picture.maxX, picture.maxX + 1] {
                for y in [picture.minY - 1, picture.minY, picture.midY, picture.maxY, picture.maxY + 1] {
                    let inside = x >= picture.minX && x <= picture.maxX && y >= picture.minY && y <= picture.maxY
                    check(P.acceptsNewTouch(CGPoint(x: x, y: y), presentation: size, bounds: bounds) == inside, "new contact only inside rendered picture")
                }
            }
            check(G.normalizedTouch(CGPoint(x: picture.midX, y: picture.maxY + 1), videoSize: size, in: bounds)?.y == 1, "already-owned drag retains legacy edge clamp")
        }
        check(!P.acceptsNewTouch(.zero, presentation: nil, bounds: bounds), "unknown video rejects new contact")
        check(!P.acceptsNewTouch(CGPoint(x: CGFloat.nan, y: 0), presentation: presentation, bounds: bounds), "invalid touch rejected")
        check(!P.acceptsNewTouch(.zero, presentation: presentation, bounds: .zero), "empty viewport rejects touch")
        print("PASS \(count - priorCount) video interaction policy assertions")
        let beforeCache = count
        let cache = DerPlayPhysicalSafeAreaPolicy.self
        let encoded = cache.encodedMeasurement(evidence)!
        check(cache.restoredMeasurement(encoded, signature: signature) == evidence, "valid measured sample roundtrip")
        check(cache.restoredMeasurement(encoded, signature: changedSignature) == nil, "different system invalidates cache")
        for direction in [nil, 0, 1, 2, 3, 4, 5, 99] as [Int?] {
            var sample = evidence; sample.measurementDirection = direction
            let valid = direction == 3 || direction == 4
            check((cache.encodedMeasurement(sample) != nil) == valid, "only landscape measurements can be stored")
            let raw = try JSONEncoder().encode(sample)
            check((cache.restoredMeasurement(raw, signature: signature) != nil) == valid, "only landscape measurements can be restored")
        }
        var invalid = evidence; invalid.measuredInsets = nil
        check(cache.encodedMeasurement(invalid) == nil, "legacy ratio-only cache not stored")
        check(cache.restoredMeasurement(try JSONEncoder().encode(invalid), signature: signature) == nil, "legacy ratio-only cache rejected")
        invalid.measuredInsets = .init(top: 0, left: 500, bottom: 0, right: 10)
        check(cache.encodedMeasurement(invalid) == nil, "invalid measured insets not stored")
        check(cache.restoredMeasurement(try JSONEncoder().encode(invalid), signature: signature) == nil, "invalid measured insets rejected")
        for data in [nil, Data(), Data("not JSON".utf8), Data(repeating: 32, count: 4097), Data(encoded.dropLast())] as [Data?] {
            check(cache.restoredMeasurement(data, signature: signature) == nil, "missing/corrupted/oversized cache rejected")
        }
        let changedScreen = E.ScreenSignature(logicalShortSide: 402, logicalLongSide: 875,
            nativeShortSide: 1206, nativeLongSide: 2625, scale: 3, nativeScale: 3, systemVersion: "test")
        check(cache.restoredMeasurement(encoded, signature: changedScreen) == nil, "different screen invalidates cache")
        let changedScale = E.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874,
            nativeShortSide: 1206, nativeLongSide: 2622, scale: 2, nativeScale: 3, systemVersion: "test")
        check(cache.restoredMeasurement(encoded, signature: changedScale) == nil, "different scale invalidates cache")
        for enabled in [false, true] { for local in [false, true] { for full in [false, true] {
            let restored = cache.restoredMeasurement(encoded, signature: signature)
            check(cache.declaration(enabled: enabled, localOnly: local, viewAreaIsFull: full,
                evidence: restored, signature: signature, width: 1748, height: 804) == (enabled && local && full ? expected : nil), "cached evidence respects scope")
        } } }
        print("PASS \(count - beforeCache) measured safe-area cache assertions")
        let beforePictures = count
        for raw in UInt8(0)...UInt8(255) {
            check(P.isPictureNALType(raw, isHEVC: false) == ([1, 2, 3, 4, 5, 19, 20, 21] as [UInt8]).contains(raw), "AVC VCL evidence")
            check(P.isPictureNALType(raw, isHEVC: true) == (raw < 32), "HEVC VCL evidence")
        }
        check(!P.isPictureNALType(nil, isHEVC: false), "missing AVC NAL type")
        check(!P.isPictureNALType(nil, isHEVC: true), "missing HEVC NAL type")
        print("PASS \(count - beforePictures) picture-bearing NAL classification assertions")

        // F04: toggle only audio, independently of codec, geometry or map.
        // Compare the actual serialized /info produced through the native
        // declaration entry, not a reconstructed plist or feature-mask mock.
        let beforeAudio = count
        for hevc in [false, true] { for map in [false, true] {
            var audioConfig = ReceiverConfiguration()
            audioConfig.videoCodec = hevc ? .h265 : .h264
            audioConfig.externalMapEnabled = map
            audioConfig.audioEnabled = true
            var enabledInfo = try decode(CarPlayInfoBuilder.build(audioConfig))
            audioConfig.audioEnabled = false
            let disabledInfo = try decode(CarPlayInfoBuilder.build(audioConfig))
            let onFeatures = CarPlayInfo.features(audio: true)
            let offFeatures = CarPlayInfo.features(audio: false)
            check((enabledInfo["features"] as? NSNumber)?.uint64Value == onFeatures, "enabled /info equals advertised feature bits")
            check((disabledInfo["features"] as? NSNumber)?.uint64Value == offFeatures, "disabled /info equals advertised feature bits")
            check(onFeatures == 0x615653aee2 && offFeatures == 0x615603a4e2, "existing enabled/disabled protocol feature masks")
            let formats = enabledInfo["audioFormats"] as? [[String: Any]] ?? []
            let latencies = enabledInfo["audioLatencies"] as? [[String: Any]] ?? []
            check(Set(formats.compactMap { $0["type"] as? Int }) == Set([100, 101, 102]), "enabled audio stream formats")
            // Freeze the exact legacy serialized latency rows, including order,
            // extra 102/default and three type-only fallbacks.
            let legacyTypes: [(Int, String)] = [(100,"compatibility"),(101,"compatibility"),(100,"default"),
                (100,"media"),(100,"alert"),(100,"telephony"),(100,"speechRecognition"),(101,"default"),
                (102,"media"),(102,"default")]
            let legacyLatencies: [[String: Any]] = legacyTypes.map {
                ["type": $0.0, "audioType": $0.1, "inputLatencyMicros": 0, "outputLatencyMicros": $0.0 == 102 ? 200000 : 50000]
            } + [100,101,102].map {
                ["type": $0, "inputLatencyMicros": 0, "outputLatencyMicros": $0 == 102 ? 200000 : 50000]
            }
            check(NSArray(array: latencies).isEqual(to: legacyLatencies), "all 13 latency rows unchanged")
            check(Set(latencies.filter { $0["audioType"] == nil }.compactMap { $0["type"] as? Int }) == Set([100, 101, 102]), "enabled type-only latency fallback")
            check(disabledInfo["audioFormats"] == nil && disabledInfo["audioLatencies"] == nil, "disabled does not declare audio formats or latency")
            var enabledModes = enabledInfo["modes"] as! [String: Any]
            let enabledResources = enabledModes["resources"] as! [[String: Any]]
            let disabledModes = disabledInfo["modes"] as! [String: Any]
            let disabledResources = disabledModes["resources"] as! [[String: Any]]
            check(enabledResources.compactMap { $0["resourceID"] as? Int } == [1, 2], "enabled screen and audio resources")
            check(disabledResources.compactMap { $0["resourceID"] as? Int } == [1], "disabled still declares screen resource")
            enabledModes["resources"] = enabledResources.filter { $0["resourceID"] as? Int != 2 }
            enabledInfo["modes"] = enabledModes
            enabledInfo["features"] = NSNumber(value: offFeatures)
            enabledInfo.removeValue(forKey: "audioFormats")
            enabledInfo.removeValue(forKey: "audioLatencies")
            check(NSDictionary(dictionary: enabledInfo).isEqual(to: disabledInfo),
                  "audio toggle preserves all other /info fields including displays, HID and app states")
        } }
        print("PASS \(count - beforeAudio) F04 audio declaration and video/HID independence assertions")
    }
}
