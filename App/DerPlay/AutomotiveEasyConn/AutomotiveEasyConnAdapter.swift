import Foundation
import CoreFoundation

/// Opt-in automotive policy. Does not redefine PXC packets or change motorcycle defaults.
/// Wire evidence: DashCast.Ford App/EasyConnWire.swift (GPL-3.0-or-later),
/// Headlink Messages.kt (Apache-2.0). See docs/automotive-easyconn-r43.md.
struct AutomotiveEasyConnAdapter: Equatable {
    let maxFPS: Int
    let touchDialect: TouchDialect
    let handshake: Handshake
    let buttonsEnabled: Bool
    let canvas: Canvas
    init(maxFPS: Int = 30, touchDialect: TouchDialect = .disabled, handshake: Handshake = .standard, buttonsEnabled: Bool = false, canvas: Canvas = .hd) {
        self.maxFPS = maxFPS == 60 ? 60 : 30
        self.touchDialect = touchDialect
        self.handshake = handshake
        self.buttonsEnabled = buttonsEnabled
        self.canvas = canvas
    }
    enum ConnectionError: LocalizedError {
        case authenticationRequired
        var errorDescription: String? {
            "车机要求身份认证；Ford 普通明文模式不支持，请手动选择正确的协议配置"
        }
    }
    static let buttonsKey = "derplay.automotiveEasyConn.fordButtons"
    static let handshakeKey = "derplay.automotiveEasyConn.handshake"
    enum Handshake: Int, CaseIterable {
        case standard, fordPlain
        var title: String { self == .standard ? "标准 PXC" : "Ford 普通明文（实验）" }
    }
    // The Ford reference uses an unauthenticated ordinary projection protocol.
    // Explicit opt-in only; never fall back from a challenged/secure session.
    static func fordClientInfo(package: String) -> [String: Any] {
        ["phoneType": "iPhone", "phoneName": "DerPlay", "packageName": package,
         "supportFunction": 0, "token": 0]
    }
    static func isFordOrdinaryCapture(_ payload: Data) -> Bool {
        guard payload.count == 32 else { return false }
        let b = Array(payload)
        func u32(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | (UInt32(b[i + $1]) << ($1 * 8)) } }
        return u32(8) == 2 && u32(4) <= 60 && u32(20) <= 100_000_000
            && b[24] & 0xF0 == 0 && b[26] <= 4 && b[27] == 0 && b[28] == 0
    }
    static let touchKey = "derplay.automotiveEasyConn.touchDialect"
    enum TouchDialect: Int, CaseIterable {
        case disabled, ford, headlink
        var title: String {
            switch self {
            case .disabled: return "关闭"
            case .ford: return "Ford（实验）"
            case .headlink: return "Headlink（实验）"
            }
        }
    }
    struct TouchEvent: Equatable {
        enum Phase { case down, move, up }
        let phase: Phase
        let x: Int
        let y: Int
    }
    // Dialects disagree on phase numbers. Never infer one from the other.
    func parseTouch(_ payload: Data) -> TouchEvent? {
        guard touchDialect != .disabled, payload.count == 10 || (touchDialect == .headlink && payload.count == 18) else { return nil }
        let b = Array(payload)
        func u16(_ i: Int) -> Int { Int(b[i]) | (Int(b[i + 1]) << 8) }
        guard u16(6) == 0, u16(8) == 0 else { return nil }
        let phase: TouchEvent.Phase
        // Ford defines the phase in the low byte; Headlink uses the whole field.
        let eventType = touchDialect == .ford ? u16(0) & 0xff : u16(0)
        switch (touchDialect, eventType) {
        case (.ford, 0), (.headlink, 2): phase = .down
        case (.ford, 2), (.headlink, 3): phase = .move
        case (.ford, 1), (.ford, 3), (.headlink, 1): phase = .up
        default: return nil
        }
        return TouchEvent(phase: phase, x: u16(2), y: u16(4))
    }
    // Inverse of CfmotoOutput's centered aspect fit. Black bars are not input targets.
    static func normalizedTouch(x: Int, y: Int, outputWidth: Int, outputHeight: Int,
                                sourceWidth: Int, sourceHeight: Int) -> (Double, Double)? {
        guard min(outputWidth, outputHeight, sourceWidth, sourceHeight) > 0 else { return nil }
        let scale = min(Double(outputWidth) / Double(sourceWidth), Double(outputHeight) / Double(sourceHeight))
        let left = (Double(outputWidth) - Double(sourceWidth) * scale) / 2
        let top = (Double(outputHeight) - Double(sourceHeight) * scale) / 2
        let sx = (Double(x) - left) / scale, sy = (Double(y) - top) / scale
        guard sx >= 0, sy >= 0, sx < Double(sourceWidth), sy < Double(sourceHeight) else { return nil }
        return (min(1, sx / Double(max(1, sourceWidth - 1))), min(1, sy / Double(max(1, sourceHeight - 1))))
    }
    // Only the documented ordinary 32-byte layout carries this field.
    static func peerBitrate(_ payload: Data) -> Int? {
        guard payload.count == 32 else { return nil }
        let b = Array(payload)
        let value = (0..<4).reduce(0) { $0 | (Int(b[20 + $1]) << ($1 * 8)) }
        return (1...100_000_000).contains(value) ? value : nil
    }

    /// Reference: Ford EasyConnWire.observeBusiness, 0x10350. Only expose numeric
    /// fields; never include raw JSON, identifiers or other values in logs.
    static func buttonDiagnostic(_ payload: Data) -> (code: Int32, type: Int32)? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        func integer(_ key: String) -> Int32? {
            guard let n = object[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue.rounded() == n.doubleValue,
                  n.doubleValue >= Double(Int32.min), n.doubleValue <= Double(Int32.max) else { return nil }
            return n.int32Value
        }
        guard let code = integer("code"), let type = integer("type") else { return nil }
        return (code, type)
    }

    // Ford EasyConnWire: type=2 is a single click. Only map semantically identical
    // existing CarPlayControl raw values; no invented discrete play/pause, volume,
    // directional focus, double-click or long-press behavior.
    func buttonAction(code: Int32, type: Int32) -> String? {
        guard handshake == .fordPlain, buttonsEnabled, type == 2 else { return nil }
        switch code {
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

    /// Called under the output session lock. A lost inter-frame reference invalidates
    /// queued decode work; recover only at a new keyframe. Re-request it at a bounded
    /// cadence if the first requested keyframe was itself dropped under load.
    struct InputGate {
        struct Admission {
            let accept: Bool
            let requestKeyframe: Bool
            let resetDecoder: Bool
            let generation: Int
        }
        private(set) var generation = 0
        private(set) var waiting = false
        private var lastRequest = -Double.infinity

        mutating func admit(queued: Int, keyframe: Bool, now: TimeInterval) -> Admission {
            if queued >= 6 {
                if !waiting { generation += 1; waiting = true; lastRequest = -.infinity }
            } else if !waiting || keyframe {
                let reset = waiting
                waiting = false
                return Admission(accept: true, requestKeyframe: false, resetDecoder: reset, generation: generation)
            }
            let request = now - lastRequest >= 0.5
            if request { lastRequest = now }
            return Admission(accept: false, requestKeyframe: request, resetDecoder: false, generation: generation)
        }
    }

    /// A successful socket write is evidence of transmission, not of decoded/displayed video.
    /// The same private IP may belong to many cars; records are never auto-applied.
    struct SentProfile: Codable, Equatable {
        let address: String
        let package: String?
        let handshake: Int
        let canvas: Int
        let maxFPS: Int
        let touchDialect: Int
        let buttonsEnabled: Bool
        let width: Int
        let height: Int
        let fps: Int
        let sentAt: Date
        var isValid: Bool {
            let fields = address.split(separator: ".", omittingEmptySubsequences: false)
            guard fields.count == 4, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && UInt8($0) != nil }),
                  let first = UInt8(fields[0]), first != 0, first != 127, first < 224,
                  Handshake(rawValue: handshake) != nil, Canvas(rawValue: canvas) != nil,
                  TouchDialect(rawValue: touchDialect) != nil, [30, 60].contains(maxFPS),
                  AutomotiveEasyConnAdapter.allowsOutput(width: width, height: height), (1...60).contains(fps) else { return false }
            return true
        }
        var detail: String { "\(width)×\(height) @ \(fps) FPS · \(Handshake(rawValue: handshake)?.title ?? "未知")" }
        /// Call only after an explicit user confirmation; never on discovery or failure.
        @discardableResult
        func restorePreferences(defaults: UserDefaults = .standard) -> Bool {
            guard isValid else { return false }
            defaults.set(handshake, forKey: AutomotiveEasyConnAdapter.handshakeKey)
            defaults.set(canvas, forKey: AutomotiveEasyConnAdapter.canvasKey)
            defaults.set(maxFPS, forKey: AutomotiveEasyConnAdapter.fpsKey)
            defaults.set(touchDialect, forKey: AutomotiveEasyConnAdapter.touchKey)
            defaults.set(buttonsEnabled, forKey: AutomotiveEasyConnAdapter.buttonsKey)
            return true
        }
        fileprivate var settingsKey: String {
            [address, package ?? "", String(handshake), String(canvas), String(maxFPS), String(touchDialect), String(buttonsEnabled)].joined(separator: "|")
        }
    }
    enum SentProfiles {
        private static let key = "derplay.automotiveEasyConn.sentProfiles.v1"
        private static let lock = NSLock()
        static func load(defaults: UserDefaults = .standard) -> [SentProfile] {
            lock.lock(); defer { lock.unlock() }
            return read(defaults)
        }
        private static func read(_ defaults: UserDefaults) -> [SentProfile] {
            guard let data = defaults.data(forKey: key), data.count <= 65_536,
                  let records = try? JSONDecoder().decode([SentProfile].self, from: data) else { return [] }
            return Array(records.filter(\.isValid).sorted { $0.sentAt > $1.sentAt }.prefix(12))
        }
        static func record(_ value: SentProfile, defaults: UserDefaults = .standard) {
            guard value.isValid else { return }
            lock.lock(); defer { lock.unlock() }
            let records = [value] + read(defaults).filter { $0.settingsKey != value.settingsKey }
            if let data = try? JSONEncoder().encode(Array(records.prefix(12))) { defaults.set(data, forKey: key) }
        }
        static func remove(_ value: SentProfile, defaults: UserDefaults = .standard) {
            lock.lock(); defer { lock.unlock() }
            if let data = try? JSONEncoder().encode(read(defaults).filter { $0.settingsKey != value.settingsKey }) { defaults.set(data, forKey: key) }
        }
    }
    func recordTransmission(address: String, package: String?, width: Int, height: Int, fps: Int) {
        SentProfiles.record(.init(address: address, package: package.map { String($0.prefix(128)) }, handshake: handshake.rawValue,
            canvas: canvas.rawValue, maxFPS: maxFPS, touchDialect: touchDialect.rawValue, buttonsEnabled: buttonsEnabled,
            width: width, height: height, fps: fps, sentAt: Date()))
    }

    static let title = "汽车亿连 PXC"
    static let detail = "无线 PXC 实验 · H.264 · 超宽屏协商 · 最高 30/60 FPS"
    static let instructions = "停车测试：打开汽车车机的无线亿连，退出官方手机投屏，手动加入车机 Wi-Fi。搜索车机或填写 IP，再启动 CarPlay。初始画布默认 1280×720，可选择超宽屏；实际发送尺寸按车机协商。声音走手机或车机蓝牙。连接协议可手动选择标准 PXC 或 Ford 普通明文（仅兼容无认证的车机，不自动降级）。中控触控默认关闭，停车时按车机协议选择 Ford 或 Headlink 单指实验；USB、自动配网尚未接通；失败请导出日志。"
    static let canvasKey = "derplay.automotiveEasyConn.canvas"
    static let fpsKey = "derplay.automotiveEasyConn.maxFPS"

    enum Canvas: Int, CaseIterable {
        case hd = 0, halfWide, wide, fullHD, compact, tall, wide1600, ultraWideSource
        var dimensions: (width: Int, height: Int) {
            switch self {
            case .hd: return (1280, 720)
            case .halfWide: return (2016, 756)
            case .wide: return (1920, 720)
            case .fullHD: return (1920, 1080)
            case .compact: return (1024, 600)
            case .tall: return (720, 1280)
            case .wide1600: return (1600, 720)
            // Existing CarPlay source validator limits each edge to 3840; output may be wider.
            case .ultraWideSource: return (3584, 672)
            }
        }
        var title: String { "\(dimensions.width)×\(dimensions.height)" }
    }

    /// Separate single-edge and total-pixel budget. Validate aligned dimensions as well.
    /// Preserve the old PXC minimum and even-width / even-height convention.
    static func allowsOutput(width: Int, height: Int) -> Bool {
        guard (240...4096).contains(width), (240...4096).contains(height) else { return false }
        return (width & ~1) * (height + height % 2) <= 3840 * 2160
    }

    func mediaPolicy(width: Int, height: Int, peerFPS: Int, peerBitrate: Int? = nil) -> (fps: Int, bitrate: Int) {
        let fps = min(maxFPS, max(1, peerFPS))
        guard Self.allowsOutput(width: width, height: height) else { return (fps, 1_000_000) }
        if let peerBitrate, (1...100_000_000).contains(peerBitrate) {
            return (fps, max(1_000_000, min(10_000_000, peerBitrate)))
        }
        // Local bitrate target: 4 Mbps on small screens, ~8 Mbps for 2016×756 @30,
        // capped at 10 Mbps; no assumption about undocumented wire bitrate fields.
        let pixels = Double(width * height)
        let base = min(10_000_000.0, max(4_000_000.0, pixels * 8_000_000 / (2016 * 756)))
        return (fps, Int(min(10_000_000.0, max(1_000_000.0, base * Double(fps) / 30))))
    }
}
