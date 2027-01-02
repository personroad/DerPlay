import Foundation

/// A head-unit screen as reported by its browser page.
struct CarScreen: Codable, Equatable {
    var width: Int
    var height: Int
    var devicePixelRatio: Double
    var refreshHz: Int
    var supportsH265: Bool?
    var lastUsed: Date
    var profileKey: String?
    var key: String { profileKey ?? "\(width)x\(height)" }
    var title: String { "\(width) × \(height)\(refreshHz > 0 ? " · \(refreshHz) Hz" : "")" }
    var subtitle: String {
        CWL("像素比 {1} · H.265 {2} · 上次使用 ", [String(describing: String(format: "%g", devicePixelRatio)), String(describing: supportsH265.map { $0 ? CWL("检测到解码支持") : CWL("未检测到解码支持") } ?? CWL("未知"))])
            + DateFormatter.localizedString(from: lastUsed, dateStyle: .short, timeStyle: .short)
    }
}

// Live browser reports are not persisted or selectable. Keep the value type
// and its identity for same-viewer rate reconciliation and old fixture decoding.
extension CarScreen {
    static func reported(_ display: BrowserDisplay) -> CarScreen {
        var profile: String?
        if let w = display.screenWidth, let h = display.screenHeight {
            let scale = Int((display.devicePixelRatio * 100).rounded())
            profile = "screen:\(min(w, h))x\(max(w, h))@\(scale)"
        }
        return CarScreen(width: display.width, height: display.height, devicePixelRatio: display.devicePixelRatio,
                         refreshHz: display.refreshHz, supportsH265: display.supportsH265, lastUsed: Date(), profileKey: profile)
    }
}
