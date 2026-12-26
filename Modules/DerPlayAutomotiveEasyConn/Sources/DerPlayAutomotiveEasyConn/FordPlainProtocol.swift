import Foundation
import CoreFoundation

/// Wire-level helpers for the optional unauthenticated Ford EasyConn compatibility dialect.
/// This is deliberately separate from the generic OpenCfMoto PXC adapter: it must never be
/// selected as an automatic downgrade after a secure/authenticated PXC challenge.
public enum FordPlainProtocol {
    public enum ConnectionError: LocalizedError {
        case authenticationRequired

        public var errorDescription: String? {
            "车机要求身份认证；Ford 普通兼容握手不支持认证挑战。"
        }
    }

    /// DashCast.Ford InstrumentDiscovery.matches: ordinary service names, including
    /// Bonjour collision suffixes. No motorcycle package TXT is required.
    public static func isServiceName(_ name: String) -> Bool {
        if name.uppercased().hasPrefix("EC_MIRROR_"), name.count > "EC_MIRROR_".count { return true }
        return name.range(of: "^EasyConn(?: \\([0-9]+\\))?$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// DashCast.Ford EasyConnWire.observeBusiness/needsBusinessReply: explicitly
    /// reject unsupported ordinary requests; never execute extension payloads.
    public static func auxiliaryBusinessReply(command: UInt32, payload: Data) -> (command: UInt32, invalid: Bool)? {
        if command == 0x10760 {
            guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let number = object["status"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite,
                  number.doubleValue.rounded() == number.doubleValue,
                  (0...3).contains(number.doubleValue) else { return (0x80000020, true) }
            return (0x10761, false)
        }
        if command == 0x10600, payload.count < 16 { return (0x80000020, true) }
        guard command & 0x80000001 == 0,
              command & 0xff000000 != 0x60000000,
              ![UInt32(262160), 196656, 196640, 196672, 66224, 17170464, 17170480, 1610612816, 17367072].contains(command) else {
            return nil
        }
        return (0x80000010, false)
    }

    public static func clientInfo(package: String) -> [String: Any] {
        ["phoneType": "iPhone", "phoneName": "DerPlay", "packageName": package,
         "supportFunction": 0, "token": 0]
    }

    /// The ordinary Ford capture request has a fixed 32-byte layout.
    public static func isOrdinaryCapture(_ payload: Data) -> Bool {
        guard payload.count == 32 else { return false }
        let bytes = Array(payload)
        func u32(_ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | (UInt32(bytes[offset + $1]) << ($1 * 8)) }
        }
        return u32(8) == 2 && u32(4) <= 60 && u32(20) <= 100_000_000
            && bytes[24] & 0xF0 == 0 && bytes[26] <= 4 && bytes[27] == 0 && bytes[28] == 0
    }

    /// Reference: Ford EasyConnWire.observeBusiness, 0x10350. Only numeric fields
    /// are exposed; raw JSON and identifiers must never be logged.
    public static func buttonDiagnostic(_ payload: Data) -> (code: Int32, type: Int32)? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        func integer(_ key: String) -> Int32? {
            guard let number = object[key] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite,
                  number.doubleValue.rounded() == number.doubleValue,
                  number.doubleValue >= Double(Int32.min),
                  number.doubleValue <= Double(Int32.max) else { return nil }
            return number.int32Value
        }
        guard let code = integer("code"), let type = integer("type") else { return nil }
        return (code, type)
    }

    /// Only map documented single-click controls with an existing CarPlay/media semantic.
    public static func buttonAction(code: Int32, type: Int32) -> String? {
        guard type == 2 else { return nil }
        switch code {
        case 4160: return "play"
        case 4163: return "pause"
        case 4161: return "next"
        case 4162: return "previous"
        case 4167: return "playPause"
        case 4224: return "back"
        case 4359: return "select"
        case 4353: return "knobPrevious"
        case 4354: return "knobNext"
        case 4144: return "siri"
        default: return nil
        }
    }
}
