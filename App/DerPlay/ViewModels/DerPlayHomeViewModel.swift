import Foundation

// Presentation only. The receiver owns running and waitingForNetwork.
struct DerPlayHomeViewModel {
    var playbackActionTitle = ""

    // Keep only the canonical home rows; protocol-specific details stay in diagnostics.
    func statusLines(_ labels: [String?]) -> [String] {
        var lines: [String] = []
        for label in labels {
            guard let text = label?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, !lines.contains(text) else { continue }
            lines.append(text)
        }
        return lines
    }

    // User-authored playful copy, displayed only in the idle home status region.
    static let idleLyrics = [
        "鲁迅说过。",
        "能连CarPlay的车才叫车。",
        "现在请启动您那辆不能连CarPlay的废铁。",
        "打开它的彩电。",
        "打开能玩游戏的麒麟科技CarLife或亿连。",
        "接着在本软件“连接中”选择相应的麒麟科技。",
        "添加您废铁上的wifi。",
        "回到主页。",
        "启动老年人采用的CarPlay"
    ]
    static let idleLyricInterval: TimeInterval = 3.2
    static let idleLyricTravel: TimeInterval = 0.65

    // Temporary presentation policy: preserve all source text, cycle it without
    // inventing content. One status remains still; longer sets may repeat.
    static func informationRowLimit(lineCount: Int) -> Int {
        lineCount <= 0 ? 0 : (lineCount == 1 ? 1 : 4)
    }

    static func informationPosition(elapsed: TimeInterval, lineCount: Int) -> (index: Int, progress: Double) {
        guard lineCount > 1 else { return (0, 0) }
        let time = elapsed.isFinite ? max(0, elapsed) : 0
        let cycle = time.truncatingRemainder(dividingBy: idleLyricInterval * Double(lineCount))
        let index = min(lineCount - 1, Int(cycle / idleLyricInterval))
        let phase = cycle - Double(index) * idleLyricInterval
        let t = max(0, min(1, (phase - idleLyricInterval + idleLyricTravel) / idleLyricTravel))
        return (index, t * t * (3 - 2 * t))
    }

    static func idleLyricPosition(elapsed: TimeInterval) -> (index: Int, progress: Double) {
        informationPosition(elapsed: elapsed, lineCount: idleLyrics.count)
    }

    enum ConnectionKind: Equatable { case browser, carLife, carLink, easyConn, instrument }

    /// Presentation only: collapse protocol-specific status strings into one
    /// connection phase. The protocol callbacks and detailed logs remain untouched.
    /// Sender queue admission is never treated as peer receipt or display confirmation.
    static func connectionLine(_ raw: String?, kind: ConnectionKind,
                               localize: (String, [String]) -> String) -> String? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        func label(_ key: String, _ args: [String] = []) -> String { localize(key, args) }
        func contains(_ phrases: [String]) -> Bool {
            phrases.contains { phrase in
                text.localizedCaseInsensitiveContains(phrase) ||
                text.localizedCaseInsensitiveContains(localize(phrase, []))
            }
        }

        if kind == .browser {
            if contains(["HTTP 启动失败", "HTTP启动失败", "浏览器服务启动失败", "端口被占用", "failed to start browser", "address already in use"]) {
                return label("接收端连接失败：{1}", [failureDetail(text, localize: localize)])
            }
            if contains(["已断开", "disconnected"]) {
                // A viewer disconnect is not a server failure. Keep the connected state
                // when other viewers remain; return to waiting only when the last one leaves.
                if let remaining = remainingBrowserViewers(in: text), remaining > 0 {
                    return label("接收端已连接，等待 CarPlay 画面…")
                }
                return label("正在等待接收端连接…")
            }
            if contains(["已开始显示 CarPlay", "started displaying CarPlay", "streamStarted"]) {
                return label("正在向接收端发送 CarPlay 画面")
            }
            if contains(["已连接浏览器", "已连接原始视频流", "browser connected", "raw video stream connected"]) {
                return label("接收端已连接，等待 CarPlay 画面…")
            }
            if contains(["等待浏览器连接", "浏览器服务已开启", "已开启，端口", "waiting for browser", "browser server ready"]) {
                return label("正在等待接收端连接…")
            }
            return nil
        }

        // These two Ninebot states carry stronger peer evidence than a normal send.
        if contains(["车机已确认收到数据，正在发送画面", "车机已确认接收画面", "head unit confirmed receipt", "confirmed receiving video data"]) {
            return label("车机已确认接收画面")
        }
        if contains(["车机已回应。手机已发送画面，车机显示状态未知。", "车机已回应，显示状态未知", "车机已回应，正在发送画面", "display state unknown", "head unit replied. video sent", "head unit responded, sending video"]) {
            return label("车机已回应，画面显示状态未知")
        }
        // A source-video interruption is not head-unit connection evidence; keep it in logs.
        if contains(["CarPlay 视频源已断开", "CarPlay video source disconnected", "video source disconnected"]) { return nil }

        let retrying = contains(["正在重试", "正在重连", "正在重新连接", "秒后重连", "等待恢复", "等待回连", "等待车机重新连接", "等待车机 Wi-Fi 恢复", "等待重新连接", "reconnecting", "retrying", "waiting for recovery", "waiting for head unit to reconnect", "waiting for reconnection", "waiting for head unit wi-fi to recover", "waiting for wi-fi to recover"])
        let hasFailure = contains(["失败", "错误", "被拒绝", "不正确", "无效", "未连接", "未包含", "未收到车机回应", "未收到车机应答", "已停止回应", "暂不可用", "无法", "请检查", "请先加入", "未响应", "超时", "占用", "网络不可达", "网络不可用", "网络连接已丢失", "连接被重置", "套接字未连接", "主机不可达", "网络断开", "failed", "error", "refused", "invalid", "not connected", "unavailable", "does not include", "not included", "stopped responding", "timed out", "timeout", "not responding", "session ended", "incorrect", "no response from head unit", "network is unreachable", "network is down", "network connection lost", "the network connection was lost", "no route to host", "connection reset", "broken pipe", "socket is not connected", "operation could not be completed", "host is down", "network is unavailable", "could not be found", "not found", "did not receive a head unit response", "address already in use"])
        if retrying {
            if hasFailure {
                return label("车机连接中断，正在重新连接…（{1}）", [failureDetail(text, localize: localize)])
            }
            return label("车机连接中断，正在重新连接…")
        }

        // A terminal source-video error is kept explicit without falsely blaming the head unit.
        if contains(["CarPlay 未提供可用画面", "CarPlay没有提供可用画面", "CarPlay video source unavailable"]) {
            return label("CarPlay 画面源异常：{1}", [failureDetail(text, localize: localize)])
        }
        if contains(["视频通道暂不可用", "video channel unavailable"]) {
            return label("车机连接异常：{1}", [failureDetail(text, localize: localize)])
        }
        if hasFailure || contains(["已断开", "会话已结束", "disconnected", "session ended"]) {
            return label("车机连接失败：{1}", [failureDetail(text, localize: localize)])
        }

        if contains(["正在连接", "正在搜索", "正在使用 EasyConn 发现", "正在探测", "正在扫描", "正在协商", "正在认证", "正在配对", "正在发现", "正在请求车机", "正在推流", "connecting", "probing", "handshaking", "negotiating", "authenticating", "scanning", "discovering", "searching", "requesting head unit", "requesting projection"]) {
            return label("正在连接车机…")
        }

        if contains(["等待车机确认视频数据", "waiting for head unit video acknowledgement", "waiting for video receipt confirmation", "正在向车机发送", "正在向车机发帧", "正在投屏", "正在发送画面", "车机正在投屏", "已向台铃", "测试图案发送中", "sending video", "sending CarPlay video", "streaming to head unit", "transmitting video"]) || (contains(["正在向车机"]) && contains(["发送 CarPlay 画面", "发送画面"])) {
            if contains(["测试图案发送中", "test pattern"]) { return label("正在向车机发送测试画面") }
            return label("正在向车机发送 CarPlay 画面")
        }

        if contains(["车机已连接", "已建立会话", "建立会话", "会话已建立", "车机已回应，等待发送画面", "车机已就绪", "head unit ready", "head unit replied, waiting for video", "connected, waiting for", "paused video", "已回连", "控制已连接", "画面已提交到发送队列", "等待 CarPlay 画面", "等待关键帧", "等待编码器输出", "等待有效 CarPlay", "车机暂停了画面", "已连接，等待", "等待车机拉帧", "head unit connected", "session established", "control connected", "frames queued for sending", "waiting for CarPlay video", "waiting for keyframe"]) {
            return label("车机已连接，等待 CarPlay 画面…")
        }

        if contains(["正在等待车机连接", "等待车机回应", "等待应答", "等待九号车机回应", "等待台铃", "等待车机回连", "等待车机 Wi-Fi", "等待车机Wi-Fi", "未发现汽车亿连候选", "等待车机配对", "等待车机连接", "收到车机 UDP 应答", "waiting for head unit", "waiting for dash", "waiting for head unit response", "waiting for head unit reply", "waiting for vehicle wi-fi", "waiting for response"]) {
            return label("正在等待车机连接…")
        }

        // Unknown informational/protocol text stays in diagnostics, not on the home dashboard.
        return nil
    }

    private static func remainingBrowserViewers(in text: String) -> Int? {
        let patterns = [#"剩余\s*(\d+)\s*台"#, #"remaining\s*(\d+)\s*(?:devices|viewers)?"#, #"(\d+)\s*(?:devices|viewers)\s*remaining"#]
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text), let value = Int(text[range]) else { continue }
            return value
        }
        return nil
    }

    private static func failureDetail(_ raw: String, localize: (String, [String]) -> String) -> String {
        var detail = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "CarLink 中继连接失败：", "CarLink 中继出错：", "CarLink 直连失败：", "CarLink 中继已断开。", "CarLink 中继握手无效",
            "自定义协议车机连接失败：", "自定义协议连接失败：", "自定义协议 H.264 解码恢复：",
            "极核连接失败：", "极核输出失败：", "九号输出失败：", "台铃连接失败：",
            "CarLife：", "CarLife:", "CarLife ", "CarLink relay connection failed:", "CarLink direct failed:", "CarLink ", "CarLink：", "Zeeho connection failed:", "Ninebot output failed:", "Tailing connection failed:", "EasyConn connection failed:", "ZxMoto ", "ZXMoto ", "ZXMOTO ", "EYLink ", "CarPlay 未提供可用画面，", "CarPlay没有提供可用画面，", "极核", "九号", "台铃", "春风", "亿连", "EasyConn "
        ]
        for prefix in prefixes where detail.hasPrefix(prefix) {
            detail.removeFirst(prefix.count)
            break
        }
        let wrappers = ["连接失败：", "连接失败:", "输出失败：", "输出失败:", "失败：", "connection failed:", "output failed:"]
        for wrapper in wrappers {
            if let range = detail.range(of: wrapper) {
                detail = String(detail[range.upperBound...])
                break
            }
        }
        if detail.contains("当前构建未包含") || detail.localizedCaseInsensitiveContains("current build does not include") || detail.localizedCaseInsensitiveContains("not included in this build") {
            return localize("当前版本未包含此连接方式。", [])
        }
        if detail.contains("持续连接失败，") {
            return localize("多次连接失败，已自动停止", [])
        }
        if detail.localizedCaseInsensitiveContains("repeated connection attempts failed") {
            return localize("多次连接失败，已自动停止", [])
        }
        if detail.hasPrefix("车机未连接：") { detail = String(detail.dropFirst("车机未连接：".count)) }
        if detail.hasPrefix("车机未响应投屏请求") { detail = String(detail.dropFirst("车机".count)) }
        if detail.hasPrefix("车机已停止回应") { detail = String(detail.dropFirst("车机".count)) }
        detail = detail.replacingOccurrences(of: #"（已重发\s*\d+\s*次\s*MIRROR_START）"#, with: "", options: .regularExpression)
        detail = detail.replacingOccurrences(of: #"\s*\(MIRROR_START retries?:?\s*\d+\)"#, with: "", options: .regularExpression)
        detail = detail.replacingOccurrences(of: #"\s*（[^）]*(?::\d+|错误\s*\d+)[^）]*）"#, with: "", options: .regularExpression)
        detail = detail.replacingOccurrences(of: #"\s*\([^)]*(?::\d+|错误\s*\d+|error\s*\d+|errno\s*\d+)[^)]*\)"#, with: "", options: [.regularExpression, .caseInsensitive])
        detail = detail.replacingOccurrences(of: #"\s*\([A-Za-z0-9_]+ErrorDomain error -?\d+\)"#, with: "", options: [.regularExpression, .caseInsensitive])
        detail = detail.replacingOccurrences(of: "，并查看连接日志里的 errno 提示", with: "")
        detail = detail.replacingOccurrences(of: "查看连接日志里的 errno 提示", with: "")
        if detail.localizedCaseInsensitiveContains("head unit not connected:") {
            detail = detail.replacingOccurrences(of: "head unit not connected:", with: "", options: .caseInsensitive)
        }
        if detail.contains("配对端口被拒绝") || detail.localizedCaseInsensitiveContains("pairing port was refused") {
            return localize("配对端口被拒绝，请确认车机已在当前 Wi-Fi 开启。", [])
        }
        if detail.contains("连接 CarLink 超时") || detail.localizedCaseInsensitiveContains("connection CarLink timed out") || detail.localizedCaseInsensitiveContains("connection to CarLink timed out") || detail.localizedCaseInsensitiveContains("CarLink connection timed out") || detail.localizedCaseInsensitiveContains("connection timed out") {
            return localize("连接超时，请核对当前 Wi-Fi 和车机 IP。", [])
        }
        if (detail.contains("无法打开") && detail.contains("配对存储")) || detail.localizedCaseInsensitiveContains("unable to open CarLink pairing storage") {
            return localize("无法打开配对存储。", [])
        }
        detail = detail.replacingOccurrences(of: "CarLink", with: "", options: .caseInsensitive)
        if detail.hasPrefix("视频连接失败，") { detail = String(detail.dropFirst("视频连接失败，".count)) }
        detail = detail.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        detail = detail.replacingOccurrences(of: #"\s+([，。！？；：])"#, with: "$1", options: .regularExpression)
        detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? localize("请检查车机连接和 Wi-Fi。", []) : detail
    }

    /// A single complete row, based exclusively on actual sender evidence.
    /// No placeholder or negotiated/configured FPS substitutes for measurements.
    // Card-only parameters: configured target uses integral FPS, telemetry uses the measured decimal FPS.
    // Missing observations stay unknown rather than being replaced with a configured value.
    static func outputParameters(width: Int?, height: Int?, codec: String, fps: Double?, configured: Bool) -> String? {
        guard let width, let height, width > 0, height > 0,
              !codec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fps, fps.isFinite, fps > 0 else { return nil }
        let rate = String(format: configured ? "%.0f FPS" : "%.1f FPS", fps)
        return "\(width)×\(height) · \(codec) · \(rate)"
    }

    static func outputLine(width: Int?, height: Int?, codec: String, fps: Double?,
                           localize: (String, [String]) -> String) -> String? {
        guard let width, let height, width > 0, height > 0,
              !codec.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fps, fps.isFinite, fps > 0 else { return nil }
        return localize("输出：{1} · {2} · {3}", ["\(width)×\(height)", codec, String(format: "%.1f FPS", fps)])
    }

    // R518 idle/starting text. Upstream remains the only session owner.
    func idlePreviewMessageKey(running: Bool, waitingForNetwork: Bool) -> String {
        // Keep the preview placeholder action-oriented in both idle and active states.
        "正在启动 CarPlay"
    }

    func playbackIsActive(running: Bool, waitingForNetwork: Bool) -> Bool {
        running || waitingForNetwork
    }
}

// One time-based height interpolation, independent of SwiftUI row transitions.
// A retarget starts at the last displayed height, never the previous target.
struct DerPlayDashboardHeightMotion {
    static let duration: TimeInterval = 0.38
    let from: CGFloat
    let to: CGFloat

    func height(at elapsed: TimeInterval) -> CGFloat {
        if elapsed <= 0 { return from }
        if elapsed >= Self.duration { return to }
        let t = CGFloat(elapsed / Self.duration)
        let eased = t * t * (3 - 2 * t)
        return from + (to - from) * eased
    }
}


/// An in-memory transaction for next-connection preferences. Editing never calls
/// the live setter. All original controls are populated before any save callback.
struct DerPlayPendingConnectionSettings {
    private struct Entry {
        let value: Any
        let prepare: () -> Void
        let commit: () -> Void
        let priority: Int
    }
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }
    // Read-only projection for saving a draft: never execute prepare/commit.
    var stagedKeys: [String] { order }
    func stagedValue(_ key: String) -> Any? { entries[key]?.value }
    func value<T>(_ key: String, fallback: T) -> T {
        // Casting a missing entry to Optional<T> can succeed as .none.
        // Distinguish absence from an explicitly staged nil before casting.
        guard let entry = entries[key], let value = entry.value as? T else { return fallback }
        return value
    }
    mutating func stage<T: Equatable>(_ key: String, current: T, value: T, priority: Int = 0,
                                      prepare: @escaping (T) -> Void = { _ in }, commit: @escaping (T) -> Void) {
        if current == value {
            entries.removeValue(forKey: key); order.removeAll { $0 == key }; return
        }
        if entries[key] == nil { order.append(key) }
        entries[key] = Entry(value: value, prepare: { prepare(value) }, commit: { commit(value) }, priority: priority)
    }
    mutating func clear() { entries.removeAll(); order.removeAll() }
    mutating func take() -> (() -> Void) {
        var indexed: [(index: Int, entry: Entry)] = []
        for (index, key) in order.enumerated() {
            if let entry = entries[key] { indexed.append((index, entry)) }
        }
        indexed.sort { lhs, rhs in
            if lhs.entry.priority == rhs.entry.priority { return lhs.index < rhs.index }
            return lhs.entry.priority < rhs.entry.priority
        }
        let batch = indexed.map { $0.entry }
        clear()
        return { batch.forEach { $0.prepare() }; batch.forEach { $0.commit() } }
    }
}
