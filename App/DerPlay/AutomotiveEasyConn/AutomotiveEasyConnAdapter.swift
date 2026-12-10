import Foundation

/// Opt-in automotive policy. Does not redefine PXC packets or change motorcycle defaults.
/// DashCast.Ford documents 4032×756 and 2016×756; the exact reference source was not available.
/// Bitrate is a local conservative estimate, not a decoded peer bitrate field.
struct AutomotiveEasyConnAdapter: Equatable {
    let maxFPS: Int
    init(maxFPS: Int = 30) { self.maxFPS = maxFPS == 60 ? 60 : 30 }

    static let title = "汽车亿连 PXC"
    static let detail = "无线 PXC 实验 · H.264 · 超宽屏协商 · 最高 30/60 FPS"
    static let instructions = "停车测试：打开汽车车机的无线亿连，退出官方手机投屏，手动加入车机 Wi-Fi。搜索车机或填写 IP，再启动 CarPlay。初始画布默认 1280×720，可选择超宽屏；实际发送尺寸按车机协商。声音走手机或车机蓝牙。中控触控、USB、自动配网尚未接通；失败请导出日志。"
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

    func mediaPolicy(width: Int, height: Int, peerFPS: Int) -> (fps: Int, bitrate: Int) {
        let fps = min(maxFPS, max(1, peerFPS))
        guard Self.allowsOutput(width: width, height: height) else { return (fps, 1_000_000) }
        // Local bitrate target: 4 Mbps on small screens, ~8 Mbps for 2016×756 @30,
        // capped at 10 Mbps; no assumption about undocumented wire bitrate fields.
        let pixels = Double(width * height)
        let base = min(10_000_000.0, max(4_000_000.0, pixels * 8_000_000 / (2016 * 756)))
        return (fps, Int(min(10_000_000.0, max(1_000_000.0, base * Double(fps) / 30))))
    }
}
