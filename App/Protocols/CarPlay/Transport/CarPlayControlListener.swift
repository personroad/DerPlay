import Foundation
import Network

/// CarPlay network listener. The host owns
/// the run and admits protocol sessions; this component owns only its listener,
/// port fallback and Bonjour advertisement. No app, protocol or UI types.
/// All start/stop and network callbacks are confined to the injected queue.
public final class CarPlayControlListener {
    public struct Advertisement {
        public let name: String
        public let deviceID: String
        public let discoveryType: String
        public let airPlayTXT: [String: String]
        public init(name: String, deviceID: String, discoveryType: String, airPlayTXT: [String: String]) {
            self.name = name; self.deviceID = deviceID
            self.discoveryType = discoveryType; self.airPlayTXT = airPlayTXT
        }
    }
    private let queue: DispatchQueue
    private let advertisement: Advertisement?
    private let isCurrent: () -> Bool
    private let localize: (String, [String]) -> String
    private let log: (String) -> Void
    private let mainLog: (String) -> Void
    private let onReady: (UInt16) -> Void
    private let onFailure: (String) -> Void
    private let onConnection: (NWConnection) -> Void
    private var listener: NWListener?
    private var publication: PublicationTicket?

    private final class PublicationTicket {
        private let lock = NSLock()
        private var valid = true
        func invalidate() { lock.lock(); valid = false; lock.unlock() }
        var isValid: Bool { lock.lock(); defer { lock.unlock() }; return valid }
    }
    // NetService publication/cleanup is always on main, in dispatch order.
    private var discoveryService: NetService?

    public init(queue: DispatchQueue, advertisement: Advertisement?, isCurrent: @escaping () -> Bool,
                localize: @escaping (String, [String]) -> String, log: @escaping (String) -> Void,
                mainLog: @escaping (String) -> Void, onReady: @escaping (UInt16) -> Void,
                onFailure: @escaping (String) -> Void, onConnection: @escaping (NWConnection) -> Void) {
        self.queue = queue; self.advertisement = advertisement; self.isCurrent = isCurrent
        self.localize = localize; self.log = log; self.mainLog = mainLog
        self.onReady = onReady; self.onFailure = onFailure; self.onConnection = onConnection
    }

    public func start(port: UInt16?) {
        guard isCurrent() else { return }
        precondition(listener == nil)
        do {
            let candidate = try NWListener(using: .tcp, on: port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
            if let advertisement {
                candidate.service = NWListener.Service(name: advertisement.name, type: "_airplay._tcp", txtRecord: NWTXTRecord(advertisement.airPlayTXT))
                candidate.serviceRegistrationUpdateHandler = { [weak self] change in
                    guard let self else { return }
                    self.log(self.localize("Bonjour 注册状态：{1}", [String(describing: change)]))
                }
            }
            listener = candidate
            let ticket = PublicationTicket()
            publication = ticket
            candidate.stateUpdateHandler = { [weak self, weak candidate] state in
                guard let self, let candidate, self.isCurrent(), self.listener === candidate else { return }
                switch state {
                case .ready:
                    guard let actualPort = candidate.port?.rawValue else {
                        self.onFailure(self.localize("监听器未获得端口", [])); return
                    }
                    self.log(self.localize("原生 RTSP 监听器已在端口 {1} 就绪", [String(describing: actualPort)]))
                    // Strong capture ensures the paired main-queue stop can clean up
                    // an already-enqueued publication even if the host retires us.
                    DispatchQueue.main.async { [self] in
                        guard ticket.isValid else { return }
                        if let advertisement = self.advertisement {
                            let service = NetService(domain: "local.", type: advertisement.discoveryType,
                                name: advertisement.name, port: Int32(actualPort))
                            service.setTXTRecord(NetService.data(fromTXTRecord: [
                                "app": Data("DerPlay".utf8), "deviceid": Data(advertisement.deviceID.utf8)]))
                            self.discoveryService?.stop(); self.discoveryService = service; service.publish()
                            self.mainLog(self.localize("正在通过 {1} 发布 {2}", [String(describing: advertisement.discoveryType), String(describing: advertisement.name)]))
                        }
                        self.onReady(actualPort)
                    }
                case .failed(let error):
                    ticket.invalidate(); self.publication = nil
                    if let port, case .posix(.EADDRINUSE) = error {
                        self.log(self.localize("端口 {1} 已被占用，正在申请可用端口", [String(describing: port)]))
                        candidate.cancel(); self.listener = nil
                        self.start(port: nil)
                    } else if self.isRecoverableListenerFailure(error) {
                        // iOS can invalidate the listening socket while HFP takes
                        // ownership of the audio route. The already admitted CarPlay
                        // control connection must remain alive, so this is a listener
                        // recovery and must not call the host's fatal onFailure path.
                        self.log(self.localize("CarPlay 监听器临时失效（{1}），保留当前会话并重启监听", [String(describing: error.localizedDescription)]))
                        candidate.cancel(); self.listener = nil
                        self.queue.asyncAfter(deadline: .now() + .milliseconds(300)) { [weak self] in
                            guard let self, self.isCurrent(), self.listener == nil else { return }
                            self.start(port: port)
                        }
                    } else if String(describing: error).contains("NoAuth") || error.localizedDescription.contains("NoAuth") {
                        self.onFailure(self.localize("Bonjour 服务注册被 iOS 拒绝（NoAuth）。请检查 Info.plist 的 NSBonjourServices 是否包含 _airplay._tcp，并在 iPhone 设置 > 隐私与安全性 > 本地网络中允许 DerPlay。", []))
                    } else { self.onFailure(self.localize("监听器失败：{1}", [String(describing: error.localizedDescription)])) }
                default: break
                }
            }
            candidate.newConnectionHandler = { [weak self, weak candidate] connection in
                guard let self, let candidate, self.isCurrent(), self.listener === candidate else { connection.cancel(); return }
                self.onConnection(connection)
            }
            candidate.start(queue: queue)
        } catch let error as NWError {
            if let port, case .posix(.EADDRINUSE) = error {
                log(localize("端口 {1} 已被占用，正在申请可用端口", [String(describing: port)]))
                start(port: nil)
            } else { onFailure(localize("无法创建监听器：{1}", [String(describing: error.localizedDescription)])) }
        } catch { onFailure(localize("无法创建监听器：{1}", [String(describing: error)])) }
    }

    private func isRecoverableListenerFailure(_ error: NWError) -> Bool {
        let description = String(describing: error).lowercased()
        let localized = error.localizedDescription.lowercased()
        let text = description + " " + localized
        let transientMarkers = [
            "defunctconnection", "connection reset", "econnreset", "enotconn",
            "epipe", "network is down", "network down", "network is unreachable",
            "enetdown", "enetreset", "econnaborted", "broken pipe", "not connected"
        ]
        return transientMarkers.contains(where: text.contains)
    }

    public func stop() {
        publication?.invalidate(); publication = nil
        DispatchQueue.main.async { [self] in discoveryService?.stop(); discoveryService = nil }
        listener?.cancel(); listener = nil
    }
}
