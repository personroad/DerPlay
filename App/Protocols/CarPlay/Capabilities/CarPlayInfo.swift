// SPDX-License-Identifier: GPL-3.0-or-later
// Capability profile adapted from PlayPort AirPlayInfoPlist/AirPlayHid.
import Foundation

/// The accessory input decision is frozen on the first /info of one control connection.
/// Later withdrawal prevents local capture but cannot claim iOS has renegotiated.
struct NativeAccessoryInputPolicy {
    private(set) var declaredUnavailable: Bool?
    mutating func declaration(liveUnavailable: Bool) -> Bool {
        if declaredUnavailable == nil { declaredUnavailable = liveUnavailable }
        return declaredUnavailable == true
    }
    func suppressCapture(liveUnavailable: Bool) -> Bool {
        declaredUnavailable == true || liveUnavailable
    }
    // Build016 device evidence: omission of all existing input fields resulted
    // in system audio routing on ordinary CarLife and generic EasyConn.
    // The OS owns the complete route; never claim physical route success.
    // Existing output-only audio profiles omit audioInputFormats. Do not invent
    // a new capability bit, change output masks, or claim the system route selected.
    static func withoutInput(_ body: Data) throws -> Data {
        guard var info = try PropertyListSerialization.propertyList(from: body, options: [], format: nil) as? [String: Any],
              var profiles = info["audioFormats"] as? [[String: Any]] else { return body }
        for i in profiles.indices { profiles[i].removeValue(forKey: "audioInputFormats") }
        info["audioFormats"] = profiles
        return try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    }
}

/// Scoped to one verified control session. nil is unknown, never a capability.
/// Only request re-establishment after an unchanged mismatch and quiet voice
/// interval; the host additionally checks foreground and system call ownership.
struct NativeInputSynchronization {
    static func preflightReady(report: Bool?, elapsed: TimeInterval, timeout: TimeInterval) -> Bool {
        report != nil || elapsed >= timeout
    }
    private var pending: Bool?
    private var quietSince: TimeInterval?
    mutating func observe(declared: Bool?, report: Bool?, voiceActive: Bool, now: TimeInterval) -> Bool? {
        guard let declared, let report, declared != report else {
            pending = nil; quietSince = nil; return nil
        }
        if pending != report { pending = report; quietSince = nil }
        guard !voiceActive else { quietSince = nil; return nil }
        if quietSince == nil { quietSince = now }
        return now - (quietSince ?? now) >= 1.0 ? report : nil
    }
}

/// Experimental native corner delegation. Apple WWDC23 documents the mask
/// and Safe Area exclusion; the exact wire keys are corroborated by the OCBM
/// published hardware trace. No new radius key, never remove an inset/override.
/// See Tools/NativeCornerMaskNotes.md. This is not a device acceptance claim.
enum NativeCornerMaskPolicy {
    enum Failure: Error { case inconsistentReply }
    static func initialFeatures(_ body: Data) -> [String]? {
        guard let values = (try? PropertyListSerialization.propertyList(from: body, format: nil)) as? [String: Any],
              values["streams"] == nil else { return nil }
        return values["features"] as? [String] ?? []
    }

    static func declaration(from baseline: Data) throws -> Data? {
        guard var info = try PropertyListSerialization.propertyList(from: baseline, format: nil) as? [String: Any],
              var displays = info["displays"] as? [[String: Any]], displays.count == 1,
              displays[0]["type"] as? Int == 110,
              var areas = displays[0]["viewAreas"] as? [[String: Any]], areas.count == 1,
              displays[0]["initialViewArea"] as? Int == 0,
              let width = displays[0]["widthPixels"] as? Int, let height = displays[0]["heightPixels"] as? Int,
              width > 0, height > 0,
              let safe = areas[0]["safeArea"] as? [String: Any],
              safe["drawUIOutsideSafeArea"] as? Bool == true else { return nil }
        func isFull(_ rect: [String: Any]) -> Bool {
            rect["originXPixels"] as? Int == 0 && rect["originYPixels"] as? Int == 0
                && rect["widthPixels"] as? Int == width && rect["heightPixels"] as? Int == height
        }
        guard isFull(areas[0]), isFull(safe) else { return nil }
        // A full, unmodified safe rectangle is redundant. The feature is
        // mutually exclusive with ANY safeArea on this display.
        areas[0].removeValue(forKey: "safeArea")
        displays[0]["viewAreas"] = areas
        displays[0]["cornerMasks"] = true
        info["displays"] = displays
        return try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    }

    static func enable(in reply: Data) throws -> Data {
        guard var values = try PropertyListSerialization.propertyList(from: reply, format: nil) as? [String: Any],
              var features = values["enabledFeatures"] as? [String] else { throw Failure.inconsistentReply }
        if !features.contains("cornerMasks") { features.append("cornerMasks") }
        values["enabledFeatures"] = features
        return try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }
}

enum CarPlayInfo {
    static let displayID = "b7e6c5a0-1111-4000-8000-000000000001"
    /// HID device uuids; reports name them in hidSendReport.
    enum HID {
        static let touch = "2a2a2a2a"
        static let knob = "2a2a2a2b"
        static let media = "2a2a2a2c"
        static let telephony = "2a2a2a2d"
    }
    static let touchContacts = ProjectionDisplayCompatibility.touchContacts
    private static let displayFeatureKnobs = 0x02
    private static let displayFeatureHighFidelityTouch = 0x08

    static func features(audio: Bool) -> UInt64 {
        // Keep the authentication capability advertised for both audio routes.
        audio ? 0x615653aee2 : 0x615653aee2 & ~UInt64(0x10000540a00)
    }

    /// 30–60 in steps of 5 (round half up), as the iPhone expects for maxFPS.
    static func sanitizedFPS(_ fps: Int) -> Int {
        let clamped = min(60, max(30, fps))
        return ((clamped - 30) + 2) / 5 * 5 + 30
    }

    /// Engine-facing declaration; host has already resolved product geometry and driver side.
    struct Configuration {
        let width: Int
        let height: Int
        let widthPhysicalMM: Int
        let maxFPS: Int
        let audioEnabled: Bool
        let deviceID: String
        let name: String
        let rightHandDrive: Bool
        let hevc: Bool
        let oemIconPNG: Data?
        let oemIconLabel: String
        let view: [String: Any]
        var externalMapEnabled = false
        var usesRawFPS = false
    }

    static func build(_ config: Configuration) -> [String: Any] {
        let view = config.view
        let widthPhysical = config.widthPhysicalMM
        let heightPhysical = max(1, Int((Double(widthPhysical) * Double(config.height) / Double(config.width)).rounded()))
        let display: [String: Any] = ["uuid": displayID, "type": 110, "maxFPS": config.usesRawFPS ? config.maxFPS : sanitizedFPS(config.maxFPS),
            "widthPixels": config.width, "heightPixels": config.height,
            "widthPhysical": widthPhysical, "heightPhysical": heightPhysical,
            "features": displayFeatureHighFidelityTouch | displayFeatureKnobs, "primaryInputDevice": 1,
            // 0 = automatic; the live day/night state follows with setNightMode.
            "uiAppearanceMode": 0, "uiAppearanceSetting": 0, "mapAppearanceMode": 0, "mapAppearanceSetting": 0,
            "viewAreas": [view], "initialViewArea": 0]
        let resource: [String: Any] = ["resourceID": 1, "transferType": 1, "transferPriority": 100,
            "takeConstraint": 100, "borrowConstraint": 100, "unborrowConstraint": 100]
        var resources = [resource]
        if config.audioEnabled { var audio = resource; audio["resourceID"] = 2; resources.append(audio) }
        let modes: [String: Any] = ["resources": resources, "appStates": [
            ["appStateID": 2, "state": false], ["appStateID": 1, "speechMode": -1], ["appStateID": 3, "state": false]]]
        let hidDevices = [
            hidDevice(HID.touch, name: CWL("DerPlay 触控屏"), descriptor: touchDescriptor(width: config.width, height: config.height)),
            hidDevice(HID.knob, name: CWL("DerPlay 旋钮"), descriptor: knobDescriptor),
            hidDevice(HID.media, name: CWL("DerPlay 多媒体键"), descriptor: mediaDescriptor),
            hidDevice(HID.telephony, name: CWL("DerPlay 电话键"), descriptor: telephonyDescriptor)
        ]
        var info: [String: Any] = ["sourceVersion": "509.11", "features": NSNumber(value: features(audio: config.audioEnabled)), "statusFlags": 4,
            "model": "DerPlay1,1", "manufacturer": "DerPlay", "deviceID": config.deviceID,
            "bluetoothIDs": [config.deviceID], "name": config.name, "rightHandDrive": config.rightHandDrive,
            "keepAliveLowPower": false, "keepAliveSendStatsAsBody": false, "modes": modes,
            "extendedFeatures": ["vocoderInfo", "enhancedRequestCarUI"],
            "displays": [display], "hidDevices": hidDevices]
        if config.externalMapEnabled {
            var map = display
            map["uuid"] = "b7e6c5a0-2222-4000-8000-000000000002"
            map["type"] = 111
            map["primaryInputDevice"] = 0
            map["features"] = 0
            map["initialURL"] = "maps:/car/instrumentcluster/map"
            info["displays"] = [display, map]
        }
        if config.hevc { info["hevcInfo"] = [String: Any]() }
        if let icon = config.oemIconPNG, let size = ProjectionDisplayCompatibility.vehicleButtonSize(config.oemIconPNG) {
            // The car button on the CarPlay home screen; tapping it sends requestUI.
            info["oemIconVisible"] = true
            info["oemIconLabel"] = config.oemIconLabel
            info["oemIcons"] = [["imageData": icon, "widthPixels": size, "heightPixels": size, "prerendered": true] as [String: Any]]
        }
        if config.audioEnabled {
            // Wireless CarPlay requires a compressed codec for every interactive
            // voice/alternate category, even when only music is currently playing.
            let profiles: [(Int, String, Int, Int)] = [
                (100, "compatibility", 0x8854, 0x54),
                (101, "compatibility", 0x8800, 0),
                (100, "default", 0x30000050, 0x30000050),
                (100, "media", 0x8800, 0),
                (100, "alert", 0x40008800, 0),
                (100, "telephony", 0x70000150, 0x70000150),
                (100, "speechRecognition", 0x20000040, 0x20000040),
                (101, "default", 0x40008800, 0),
                (102, "media", 0xc00000, 0)]
            info["audioFormats"] = profiles.map { type, audioType, output, input -> [String: Any] in
                var entry: [String: Any] = ["type": type, "audioType": audioType, "audioOutputFormats": output]
                if input != 0 { entry["audioInputFormats"] = input }
                return entry
            }
            // A type-only latency entry is the fallback for requests without an audioType.
            // Non-zero output latency matches the real prebuffer in CarPlayAudio (40 ms PCM/Opus, 180 ms AAC).
            info["audioLatencies"] = (profiles.map { ($0.0, $0.1) } + [(102,"default")]).map { ["type": $0.0, "audioType": $0.1, "inputLatencyMicros": 0, "outputLatencyMicros": $0.0 == 102 ? 200000 : 50000] as [String: Any] }
                + [100, 101, 102].map { ["type": $0, "inputLatencyMicros": 0, "outputLatencyMicros": $0 == 102 ? 200000 : 50000] as [String: Any] }
        }
        return info
    }

    static func audioDeclarationEvidence(_ body: Data) -> String {
        guard let info = (try? PropertyListSerialization.propertyList(from: body, options: [], format: nil)) as? [String: Any] else {
            return "audioFormats=unavailable"
        }
        guard let profiles = info["audioFormats"] as? [[String: Any]] else { return "audioFormats=absent" }
        let entries = profiles.compactMap { entry -> String? in
            guard let type = entry["type"] as? Int, let category = entry["audioType"] as? String,
                  let output = entry["audioOutputFormats"] as? Int else { return nil }
            let input = entry["audioInputFormats"] as? Int ?? 0
            return "\(type)/\(category):out=0x\(String(output, radix: 16))/in=0x\(String(input, radix: 16))"
        }
        return "audioFormats=\(entries.joined(separator: ","))"
    }

    /// Distinguish absent from explicit zero on the actual binary plist. The
    /// legacy numeric summary alone conflated these two wire representations.
    static func inputFieldEvidence(_ body: Data) -> String {
        guard let info = (try? PropertyListSerialization.propertyList(from: body, options: [], format: nil)) as? [String: Any],
              let profiles = info["audioFormats"] as? [[String: Any]] else { return "inputFields=absent" }
        return "inputFields=" + profiles.compactMap { entry -> String? in
            guard let type = entry["type"] as? Int, let role = entry["audioType"] as? String else { return nil }
            let value = (entry["audioInputFormats"] as? Int).map { "0x" + String($0, radix: 16) } ?? "absent"
            return "\(type)/\(role):\(value)"
        }.joined(separator: ",")
    }

    /// Inspect only geometry in the actual serialized response, never identifiers or credentials.
    static func declarationEvidence(_ body: Data) -> String {
        guard let info = (try? PropertyListSerialization.propertyList(from: body, options: [], format: nil)) as? [String: Any],
              let display = (info["displays"] as? [[String: Any]])?.first,
              let areas = display["viewAreas"] as? [[String: Any]] else { return "unavailable" }
        func rect(_ fields: [String: Any]) -> String {
            guard let w = fields["widthPixels"] as? Int, let h = fields["heightPixels"] as? Int else { return "unknown" }
            return "\(fields["originXPixels"] as? Int ?? 0),\(fields["originYPixels"] as? Int ?? 0),\(w),\(h)"
        }
        let initial = display["initialViewArea"] as? Int ?? -1
        guard areas.indices.contains(initial) else { return "displayXYWH=\(rect(display)) areas=\(areas.count) initial=unknown" }
        let view = areas[initial]
        let safe = (view["safeArea"] as? [String: Any]).map(rect) ?? "unknown"
        let draw = (view["safeArea"] as? [String: Any])?["drawUIOutsideSafeArea"] as? Bool
        return "displayXYWH=\(rect(display)) areas=\(areas.count) initial=\(initial) viewXYWH=\(rect(view)) safeXYWH=\(safe) drawOutside=\(draw.map { $0 ? "true" : "false" } ?? "unknown")"
    }

    private static func hidDevice(_ uuid: String, name: String, descriptor: Data) -> [String: Any] {
        ["hidProductID": 1, "hidVendorID": 2, "hidCountryCode": 0, "uuid": uuid, "name": name,
         "displayUUID": displayID, "hidDescriptor": descriptor]
    }

    // MARK: HID reports

    struct TouchContact { let slot: Int; let x: UInt16; let y: UInt16; let down: Bool }
    /// 6 bytes per slot: [slot, tip, xL, xH, yL, yH]. Slots without a contact report up.
    static func touchReport(_ contacts: [TouchContact]) -> Data {
        var report = Data(count: 6 * touchContacts)
        for slot in 0..<touchContacts {
            report[slot * 6] = UInt8(slot)
        }
        // Reverse traversal preserves the original first-contact-wins rule.
        for contact in contacts.reversed() {
            guard (0..<touchContacts).contains(contact.slot) else { continue }
            let offset = contact.slot * 6
            report[offset + 1] = contact.down ? 1 : 0
            report[offset + 2] = UInt8(truncatingIfNeeded: contact.x); report[offset + 3] = UInt8(truncatingIfNeeded: contact.x >> 8)
            report[offset + 4] = UInt8(truncatingIfNeeded: contact.y); report[offset + 5] = UInt8(truncatingIfNeeded: contact.y >> 8)
        }
        return report
    }
    /// [select | home<<1 | back<<2, x, y, wheel].
    static func knobReport(select: Bool = false, home: Bool = false, back: Bool = false, wheel: Int8 = 0) -> Data {
        Data([(select ? 1 : 0) | (home ? 2 : 0) | (back ? 4 : 0), 0, 0, UInt8(bitPattern: wheel)])
    }
    /// Indices into the media descriptor's usage array.
    enum MediaKey: UInt8 { case play = 1, pause = 2, playPause = 3, next = 4, previous = 5 }
    /// Indices into the telephony descriptor's usage array.
    enum TelephonyKey: UInt8 { case hookSwitch = 1, flash = 2, drop = 3, mute = 4 }

    // MARK: HID descriptors

    private static func touchDescriptor(width: Int, height: Int) -> Data {
        let finger: [UInt8] = [0x05,0x0d,0x09,0x22,0xa1,0x02,0x09,0x38,0x75,0x08,0x95,0x01,0x81,0x02,
            0x15,0x00,0x25,0x01,0x09,0x33,0x75,0x01,0x95,0x01,0x81,0x02,0x95,0x07,0x81,0x03,
            0x05,0x01,0x26,UInt8(truncatingIfNeeded: width),UInt8(truncatingIfNeeded: width >> 8),
            0x09,0x30,0x75,0x10,0x95,0x01,0x81,0x02,0x26,UInt8(truncatingIfNeeded: height),UInt8(truncatingIfNeeded: height >> 8),
            0x09,0x31,0x81,0x02,0xc0]
        return Data([0x05,0x0d,0x09,0x04,0xa1,0x01] + Array(repeating: finger, count: touchContacts).flatMap { $0 } + [0xc0])
    }
    /// Multi-axis controller: button 1 = select, consumer AC Home / AC Back, 5 pad bits,
    /// absolute X/Y (unused, kept 0) and a relative wheel for focus movement.
    private static let knobDescriptor = Data([
        0x05,0x01,0x09,0x08,0xa1,0x01,
        0x05,0x09,0x09,0x01,0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x01,0x81,0x02,
        0x05,0x0c,0x0a,0x23,0x02,0x0a,0x24,0x02,0x95,0x02,0x81,0x02,
        0x95,0x05,0x81,0x01,
        0x05,0x01,0x09,0x01,0xa1,0x00,
        0x09,0x30,0x09,0x31,0x15,0x81,0x25,0x7f,0x75,0x08,0x95,0x02,0x81,0x02,0xc0,
        0x09,0x38,0x15,0x81,0x25,0x7f,0x75,0x08,0x95,0x01,0x81,0x06,0xc0])
    /// Consumer control, 1-byte array: none, Play, Pause, Play/Pause, Next, Previous, AC Search.
    private static let mediaDescriptor = Data([
        0x05,0x0c,0x09,0x01,0xa1,0x01,0x15,0x00,0x25,0x06,0x05,0x0c,
        0x0a,0x00,0x00,0x0a,0xb0,0x00,0x0a,0xb1,0x00,0x0a,0xcd,0x00,
        0x0a,0xb5,0x00,0x0a,0xb6,0x00,0x0a,0x9e,0x02,
        0x75,0x08,0x95,0x01,0x81,0x00,0xc0])
    /// Telephony, 1-byte array: none, Hook Switch, Flash, Drop, Mute, keypad 0–9 * #, keyboard delete.
    private static let telephonyDescriptor = Data([
        0x05,0x0b,0x09,0x07,0xa1,0x01,0x15,0x00,0x25,0x11,0x05,0x0b,
        0x09,0x00,0x09,0x20,0x09,0x21,0x09,0x26,0x09,0x2f,
        0x09,0xb0,0x09,0xb1,0x09,0xb2,0x09,0xb3,0x09,0xb4,0x09,0xb5,
        0x09,0xb6,0x09,0xb7,0x09,0xb8,0x09,0xb9,0x09,0xba,0x09,0xbb,
        0x05,0x07,0x09,0x2a,
        0x75,0x08,0x95,0x01,0x81,0x00,0xc0])
}
