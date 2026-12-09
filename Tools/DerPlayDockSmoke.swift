// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Only the Darwin-dependent configuration is substituted; the actual plist
// builder, upstream DisplayViewArea and R518 Dock enum are compiled unchanged.
struct ReceiverConfiguration {
    enum Codec { case h264, h265 }
    var width = 1920, height = 1080, maxFPS = 30, widthPhysicalMM = 200
    var audioEnabled = false, rightHandDrive = false
    var dockPosition: DerPlayDockPosition = .automatic
    var name = "DerPlay", deviceID = "00:11:22:33:44:55", oemIconLabel = "DerPlay"
    var oemIconPNG: Data? = nil
    var videoCodec: Codec = .h264
    var viewArea = DisplayViewArea.full
}

@main struct DerPlayDockSmoke {
    static func main() throws {
        var count = 0
        func check(_ pass: Bool, _ label: String) {
            precondition(pass, label); count += 1
        }
        func decode(_ fields: [String: Any]) throws -> [String: Any] {
            let wire = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            return try PropertyListSerialization.propertyList(from: wire, format: nil) as! [String: Any]
        }
        var config = ReceiverConfiguration()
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
                        let baseline = try decode(CarPlayInfo.build(config))
                        #if VERIFY_UPSTREAM
                        let upstream = try decode(UpstreamCarPlayInfo.build(config))
                        check(NSDictionary(dictionary: baseline).isEqual(to: upstream), "automatic identical to upstream")
                        #endif
                        for choice in DerPlayDockPosition.allCases {
                            config.dockPosition = choice
                            var actual = try decode(CarPlayInfo.build(config))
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
    }
}
