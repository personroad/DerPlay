import UIKit
import Network
import NetworkExtension
import CoreLocation

// R246: independent read-only observation, not connection setup or recovery.
final class DerPlayNetworkInspectionPage: NSObject, CLLocationManagerDelegate {
    private weak var page: SettingsPageController?
    private let location = CLLocationManager()
    private let queue = DispatchQueue(label: "derplay.network-inspection")
    private var defaultMonitor: NWPathMonitor?
    private var wifiMonitor: NWPathMonitor?
    private var visible = false
    private var epoch = UUID()
    private var state = DerPlayNetworkInspectionState()
    private var refreshWork: DispatchWorkItem?

    static func make() -> SettingsPageController {
        let inspection = DerPlayNetworkInspectionPage()
        let page = SettingsPageController(title: CWL("当前网络")) { inspection.sections() }
        inspection.page = page
        page.onAppear = { inspection.appear() }
        page.onLeave = { inspection.leave() }
        return page
    }
    private override init() {
        super.init()
        location.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(suspend), name: UIApplication.willResignActiveNotification, object: nil)
    }
    deinit {
        refreshWork?.cancel(); defaultMonitor?.cancel(); wifiMonitor?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    private func appear() { visible = true; resume() }
    private func leave() { visible = false; suspend() }
    @objc private func resume() {
        guard visible, UIApplication.shared.applicationState == .active, defaultMonitor == nil else { return }
        let token = UUID(); epoch = token
        let general = NWPathMonitor()
        let wifi = NWPathMonitor(requiredInterfaceType: .wifi)
        defaultMonitor = general; wifiMonitor = wifi
        general.pathUpdateHandler = { [weak self] path in
            let route = Self.route(for: path)
            DispatchQueue.main.async {
                guard let self, self.isCurrent(token) else { return }
                self.state.updateRoute(route); self.scheduleRead()
            }
        }
        wifi.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self, self.isCurrent(token) else { return }
                self.state.updateWiFiPath(available); self.scheduleRead()
            }
        }
        general.start(queue: queue); wifi.start(queue: queue)
        scheduleRead()
    }
    @objc private func suspend() {
        epoch = UUID(); refreshWork?.cancel(); refreshWork = nil
        defaultMonitor?.cancel(); wifiMonitor?.cancel()
        defaultMonitor = nil; wifiMonitor = nil
        state = DerPlayNetworkInspectionState()
    }
    private func isCurrent(_ token: UUID) -> Bool {
        visible && epoch == token && defaultMonitor != nil && UIApplication.shared.applicationState == .active
    }
    private static func route(for path: Network.NWPath) -> DerPlayNetworkInspectionState.Route {
        guard path.status == .satisfied else { return .unavailable }
        let wifi = path.usesInterfaceType(.wifi), cellular = path.usesInterfaceType(.cellular)
        if wifi && cellular { return .wifiAndCellular }
        if wifi { return .wifi }; if cellular { return .cellular }
        if path.usesInterfaceType(.wiredEthernet) { return .wired }
        return .other
    }
    private func scheduleRead() {
        guard isCurrent(epoch) else { return }
        refreshWork?.cancel()
        let token = epoch, ticket = state.beginRead()
        page?.reload()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isCurrent(token), self.state.isPending(ticket) else { return }
            self.readIdentity(epoch: token, ticket: ticket)
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
    private func readIdentity(epoch token: UUID, ticket: UUID) {
        // nil is ambiguous; do not infer Wi-Fi disconnection from it.
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            let ssid = network?.ssid, bssid = network?.bssid
            DispatchQueue.main.async {
                guard let self, self.isCurrent(token), self.state.finishRead(ticket, ssid: ssid, bssid: bssid) else { return }
                self.page?.reload()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.isCurrent(token), self.state.finishRead(ticket, ssid: nil, bssid: nil) else { return }
            self.page?.reload()
        }
    }
    private func requestPermissionAndRefresh() {
        guard isCurrent(epoch) else { return }
        // Only explicit user action requests permission. No coordinate collection.
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        else if location.authorizationStatus == .denied ||
                ((location.authorizationStatus == .authorizedWhenInUse || location.authorizationStatus == .authorizedAlways) && location.accuracyAuthorization != .fullAccuracy) {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        } else { scheduleRead() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard isCurrent(epoch), manager.authorizationStatus != .notDetermined else { return }
        scheduleRead()
    }
    private func routeText() -> String {
        switch state.route {
        case .checking: return CWL("检测中…")
        case .unavailable: return CWL("暂无可用路径")
        case .wifi: return "Wi-Fi"
        case .cellular: return CWL("蜂窝网络")
        case .wifiAndCellular: return CWL("Wi-Fi 和蜂窝网络")
        case .wired: return CWL("有线网络")
        case .other: return CWL("其他网络路径")
        }
    }
    private func permissionText() -> String {
        switch location.authorizationStatus {
        case .notDetermined: return CWL("尚未授权")
        case .restricted, .denied: return CWL("未允许定位")
        case .authorizedAlways, .authorizedWhenInUse:
            return location.accuracyAuthorization == .fullAccuracy ? CWL("已允许精确定位") : CWL("未允许精确定位")
        @unknown default: return CWL("未知")
        }
    }
    private func presetMatchText() -> String {
        switch state.presetMatch(names: WiFiPresetStore.inspectionNames()) {
        case .checking: return CWL("检测中…")
        case .identityUnavailable: return CWL("网络名称不可用")
        case .presetsUnavailable: return CWL("预设数据不可读取")
        case .unmatched: return CWL("无匹配预设")
        case .nameMatched: return CWL("名称匹配")
        }
    }
    private func identityDiagnostic() -> String {
        if state.identityStatus == .checking { return CWL("检测中…") }
        if state.identity != nil {
            return state.identity?.bssid == nil ? CWL("名称已读取，BSSID 不可用") : CWL("网络身份已读取")
        }
        if location.authorizationStatus == .notDetermined { return CWL("请先尝试定位授权") }
        if location.authorizationStatus == .denied || location.authorizationStatus == .restricted || location.accuracyAuthorization != .fullAccuracy {
            return CWL("请检查定位及精确位置授权")
        }
        return CWL("请核验实际签名权限；系统未提供具体原因")
    }
    private func sections() -> [SettingsSection] {
        let pending = CWL("检测中…"), unknown = CWL("未能读取")
        let identityFallback = state.identityStatus == .checking ? pending : unknown
        let wifi = state.wifiPathAvailable.map { $0 ? CWL("可用") : CWL("暂无可用路径") } ?? pending
        let address = (state.wifiPathAvailable == true || state.identity != nil) ? ReceiverConfiguration.wifiIPv4Address() : nil
        return [
            SettingsSection(footer: CWL("读取 SSID 和 BSSID 需要系统允许及有效的 Wi-Fi 信息签名权限。读不到名称不代表 Wi-Fi 已断开。仅本页临时显示，不保存或上传网络标识。"), [
                .info(CWL("定位授权"), permissionText()),
                .info(CWL("身份读取诊断"), identityDiagnostic()),
                .action(CWL("刷新网络检测"), icon: ("arrow.clockwise", .systemBlue)) { [weak self] in self?.scheduleRead() },
                .action(CWL("检查定位授权并刷新"), icon: ("location", .systemBlue)) { [weak self] in self?.requestPermissionAndRefresh() }
            ]),
            SettingsSection(footer: CWL("网络路径仅表示可用的通信路径，不代表已连接特定车机或可访问互联网。"), [
                .info(CWL("系统默认网络路径"), routeText()), .info(CWL("Wi-Fi 通信路径"), wifi),
                .info(CWL("Wi-Fi 名称（SSID）"), state.identity?.ssid ?? identityFallback),
                .info("BSSID", state.identity?.bssid ?? identityFallback), .info("Wi-Fi IPv4 (en0)", address ?? unknown)
            ]),
            SettingsSection(footer: CWL("仅比较已保存的 Wi-Fi 名称，不代表已确认车机身份，也不会自动连接。"), [
                .info(CWL("历史 Wi-Fi 预设"), presetMatchText())
            ])
        ]
    }
}
