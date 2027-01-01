// SPDX-License-Identifier: AGPL-3.0-or-later
// Adapted from OpenCfMoto iOS OpenCfMotoApple/BonjourDashDiscovery.swift.
// The PXC discovery contract and result handling remain upstream-compatible; this adapter adds
// DerPlay's selected-Wi-Fi subnet / optional explicit-host boundary.

import Foundation
import DerPlayEasyConnCore

/// Restricts discovery and outbound probes to the currently selected bike Wi-Fi subnet.
/// An explicit user-supplied host narrows the policy to that host; it never broadens it.
struct EasyConnPeerPolicy: Sendable {
    let localIP: String
    let expectedHost: String?
    private let localInterface: InterfaceAddress
    private let allowLoopbackForTesting: Bool

    init(localIP: String, expectedHost: String? = nil, allowLoopbackForTesting: Bool = false,
         interfaces: [InterfaceAddress] = InterfaceAddresses.current()) {
        self.localIP = localIP
        self.expectedHost = expectedHost.flatMap { $0.isEmpty ? nil : $0 }
        self.allowLoopbackForTesting = allowLoopbackForTesting
        self.localInterface = interfaces.first(where: { $0.ipv4 == localIP && $0.isUp && !$0.isLoopback })
            ?? InterfaceAddress(name: "configured-wifi", ipv4: localIP, netmask: "255.255.255.0")
    }

    func allows(_ host: String) -> Bool {
        guard Self.isUsableIPv4(host, allowLoopbackForTesting: allowLoopbackForTesting), host != localIP,
              InterfaceAddresses.contains(localInterface, host) else { return false }
        if let expectedHost { return host == expectedHost }
        return true
    }

    static func isUsableIPv4(_ host: String, allowLoopbackForTesting: Bool = false) -> Bool {
        guard let value = InterfaceAddresses.parseIPv4(host) else { return false }
        let first = value >> 24
        return value != 0 && value != UInt32.max
            && (allowLoopbackForTesting || first != 127)
            && !(224...239).contains(first)
    }
}

struct EasyConnNormalizedTouch: Equatable, Sendable {
    let id: Int
    let x: Double
    let y: Double
}

/// Tracks the active contacts emitted by OpenCfMoto and maps canvas pixels to CarPlay 0…1 space.
/// The returned array is a full source snapshot, so a removed pointer becomes a HID release.
struct EasyConnTouchState {
    private var active: [Int: DashTouch] = [:]
    private var rejected = Set<Int>()

    static func inside(_ touch: DashTouch, canvas: VideoCanvas) -> Bool {
        touch.x >= 0 && touch.y >= 0 && touch.x < canvas.width && touch.y < canvas.height
    }
    mutating func update(_ touch: DashTouch, canvas: VideoCanvas, strictBounds: Bool = false) -> [EasyConnNormalizedTouch]? {
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        if strictBounds {
            let id = touch.pointerId
            switch touch.action {
            case .down:
                rejected.remove(id)
                guard Self.inside(touch, canvas: canvas) else {
                    rejected.insert(id)
                    return active.removeValue(forKey: id) == nil ? nil : snapshot(canvas: canvas)
                }
                active[id] = touch
            case .move:
                guard !rejected.contains(id), active[id] != nil else { return nil }
                guard Self.inside(touch, canvas: canvas) else {
                    rejected.insert(id); active.removeValue(forKey: id)
                    return snapshot(canvas: canvas)
                }
                active[id] = touch
            case .up:
                rejected.remove(id)
                guard active.removeValue(forKey: id) != nil else { return nil }
            }
        } else {
            switch touch.action {
            case .down, .move: active[touch.pointerId] = touch
            case .up: active.removeValue(forKey: touch.pointerId)
            }
        }
        return snapshot(canvas: canvas)
    }

    func snapshot(canvas: VideoCanvas) -> [EasyConnNormalizedTouch] {
        guard canvas.width > 0, canvas.height > 0 else { return [] }
        return active.values.sorted { $0.pointerId < $1.pointerId }.map { touch in
            EasyConnNormalizedTouch(
                id: touch.pointerId,
                x: min(1, max(0, Double(touch.x) / Double(max(canvas.width - 1, 1)))),
                y: min(1, max(0, Double(touch.y) / Double(max(canvas.height - 1, 1))))
            )
        }
    }

    mutating func reset() { active.removeAll(); rejected.removeAll() }
    var count: Int { active.count }
}

#if canImport(Network)
import Network

/// OpenCfMoto's Bonjour `_EasyConn._tcp` discovery adapter, filtered to the selected bike network.
/// A valid TXT `ip` + `port` is used directly; otherwise NWConnection resolves the service to IPv4.
enum EasyConnWiFiRoute {
    /// Read the actual Wi-Fi gateway when Network.framework exposes it (iOS 17+). On local-only
    /// bike hotspots / older iOS, return nil and let OpenCfMoto's subnet-.1 / known-address ladder run.
    static func currentGateway(timeout: TimeInterval = 0.45) -> String? {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        let queue = DispatchQueue(label: "derplay.opencfmoto.wifi-route")
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var gateway: String?
        var completed = false
        monitor.pathUpdateHandler = { path in
            var candidate: String?
            if #available(iOS 17.0, macOS 14.0, macCatalyst 17.0, *) {
                candidate = path.gateways.compactMap { endpoint -> String? in
                    guard case .hostPort(let host, _) = endpoint, case .ipv4(let address) = host else { return nil }
                    return String(describing: address)
                }.first(where: { EasyConnPeerPolicy.isUsableIPv4($0) })
            }
            lock.lock()
            if !completed {
                gateway = candidate
                completed = true
                lock.unlock()
                semaphore.signal()
            } else {
                lock.unlock()
            }
        }
        monitor.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + max(0, timeout))
        monitor.cancel()
        lock.lock(); defer { lock.unlock() }
        return gateway
    }
}

final class EasyConnBonjourDiscovery: DashDiscovery, @unchecked Sendable {
    private let policy: EasyConnPeerPolicy
    private let serviceType: String
    private let requiredInterfaceType: NWInterface.InterfaceType?
    private let resolveTimeout: TimeInterval
    private let collectionGrace: TimeInterval

    init(localIP: String, expectedHost: String? = nil,
         serviceType: String = "_EasyConn._tcp", requiredInterfaceType: NWInterface.InterfaceType? = .wifi,
         resolveTimeout: TimeInterval = 3, collectionGrace: TimeInterval = 0) {
        policy = EasyConnPeerPolicy(localIP: localIP, expectedHost: expectedHost)
        self.serviceType = serviceType
        self.requiredInterfaceType = requiredInterfaceType
        self.resolveTimeout = resolveTimeout
        self.collectionGrace = collectionGrace
    }

    func discover(timeout: TimeInterval) async -> [DiscoveredDash] {
        let session = BonjourBrowseSession(serviceType: serviceType, interface: requiredInterfaceType,
                                           resolveTimeout: resolveTimeout, collectionGrace: collectionGrace, policy: policy)
        return await session.run(timeout: timeout)
    }
}

/// Shared discovery for settings and automatic startup. Browse on the selected
/// Wi-Fi, and keep the older NetService lookup for receivers NWBrowser misses.
final class EasyConnDashDiscovery: DashDiscovery, @unchecked Sendable {
    private let expectedHost: String?
    private let policy: EasyConnPeerPolicy
    private let browser: EasyConnBonjourDiscovery

    init(localIP: String, expectedHost: String? = nil) {
        self.expectedHost = expectedHost
        self.policy = EasyConnPeerPolicy(localIP: localIP, expectedHost: expectedHost)
        self.browser = EasyConnBonjourDiscovery(localIP: localIP, expectedHost: expectedHost, collectionGrace: 0.25)
    }

    func discover(timeout: TimeInterval) async -> [DiscoveredDash] {
        guard timeout > 0, !Task.isCancelled else { return [] }
        let started = ProcessInfo.processInfo.systemUptime
        let found = await browser.discover(timeout: min(timeout, 5))
        guard !Task.isCancelled else { return [] }
        guard found.isEmpty else { return found }
        let remaining = timeout - (ProcessInfo.processInfo.systemUptime - started)
        guard remaining > 0 else { return [] }
        return await discoverWithNetService(timeout: min(remaining, 4))
    }

    private func discoverWithNetService(timeout: TimeInterval) async -> [DiscoveredDash] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [expectedHost, policy] in
                let found = EasyConnDiscovery.findAll(expected: expectedHost, timeout: timeout)
                    .filter { policy.allows($0.address) }
                    .map { DiscoveredDash(host: $0.address, port: $0.port, txt: ["packagename": $0.package]) }
                continuation.resume(returning: found)
            }
        }
    }
}

private final class BonjourBrowseSession: @unchecked Sendable {
    private let serviceType: String
    private let interface: NWInterface.InterfaceType?
    private let resolveTimeout: TimeInterval
    private let collectionGrace: TimeInterval
    private let policy: EasyConnPeerPolicy
    private let queue = DispatchQueue(label: "derplay.opencfmoto.bonjour")
    private let lock = NSLock()
    private var browser: NWBrowser?
    private var found: [DiscoveredDash] = []
    private var seen = Set<String>()
    private var resolving: [String: NWConnection] = [:]
    private var finished = false
    private var collectionWindowEnded = false
    private var continuation: CheckedContinuation<[DiscoveredDash], Never>?

    init(serviceType: String, interface: NWInterface.InterfaceType?, resolveTimeout: TimeInterval, collectionGrace: TimeInterval,
         policy: EasyConnPeerPolicy) {
        self.serviceType = serviceType
        self.interface = interface
        self.resolveTimeout = resolveTimeout
        self.collectionGrace = collectionGrace
        self.policy = policy
    }

    func run(timeout: TimeInterval) async -> [DiscoveredDash] {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.lock()
                guard !finished else {
                    let result = found
                    lock.unlock()
                    continuation.resume(returning: result)
                    return
                }
                self.continuation = continuation
                lock.unlock()
                start(timeout: timeout)
            }
        } onCancel: { [weak self] in
            self?.finish(reason: "cancelled")
        }
    }

    private func start(timeout: TimeInterval) {
        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = false
        if let interface { parameters.requiredInterfaceType = interface }
        let nextBrowser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: parameters)
        lock.lock()
        guard !finished else { lock.unlock(); return }
        browser = nextBrowser
        lock.unlock()

        nextBrowser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed(let error):
                Log.w("DISC", "[DISC] Bonjour browse failed: \(error)")
                self.finish(reason: "failed")
            case .waiting(let error):
                if case .dns(let code) = error, Int32(code) == -65570 {
                    Log.w("DISC", "[DISC] Bonjour blocked by iOS Local Network permission")
                    self.finish(reason: "denied")
                }
            default: break
            }
        }
        nextBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handle(results)
        }
        Log.i("DISC", "[DISC] discovering \(serviceType) on selected Wi-Fi…")
        nextBrowser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + max(0, timeout)) { [weak self] in
            self?.finish(reason: "timeout")
        }
    }

    private func handle(_ results: Set<NWBrowser.Result>) {
        for result in results {
            let key = String(describing: result.endpoint)
            lock.lock()
            let isNew = !finished && !seen.contains(key)
            if isNew { seen.insert(key) }
            lock.unlock()
            guard isNew else { continue }

            let txt: [String: String]
            if case .bonjour(let record) = result.metadata { txt = record.dictionary }
            else { txt = [:] }

            if let endpoint = Self.txtEndpoint(txt), policy.allows(endpoint.host) {
                accept(DiscoveredDash(host: endpoint.host, port: endpoint.port, txt: txt), source: "TXT")
                continue
            }
            resolve(result.endpoint, name: key, key: key, txt: txt)
        }
    }

    private static func txtValue(_ txt: [String: String], _ key: String) -> String? {
        let value = txt[key] ?? txt.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame })?.value
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func txtEndpoint(_ txt: [String: String]) -> (host: String, port: UInt16)? {
        guard let host = txtValue(txt, "ip"), EasyConnPeerPolicy.isUsableIPv4(host),
              let rawPort = txtValue(txt, "port"), let value = Int(rawPort), (1...65535).contains(value) else { return nil }
        return (host, UInt16(value))
    }

    private func resolve(_ endpoint: NWEndpoint, name: String, key: String, txt: [String: String]) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = max(1, Int(resolveTimeout.rounded(.up)))
        let parameters = NWParameters(tls: nil, tcp: tcp)
        if let interface { parameters.requiredInterfaceType = interface }
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: parameters)

        lock.lock()
        guard !finished else { lock.unlock(); return }
        resolving[key] = connection
        lock.unlock()

        let once = CompletionGate()
        let complete: @Sendable (String?) -> Void = { [weak self] error in
            guard once.claim() else { return }
            connection.cancel()
            self?.queue.async { connection.stateUpdateHandler = nil }
            self?.resolveEnded(key)
            if let error { Log.w("DISC", "[DISC] resolve failed for \(name): \(error)") }
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                let endpoint = Self.ipv4Endpoint(connection.currentPath?.remoteEndpoint)
                if let endpoint {
                    self?.accept(DiscoveredDash(host: endpoint.host, port: endpoint.port, txt: txt), source: "resolve")
                }
                complete(nil)
            case .waiting(let error):
                complete("\(error)")
            case .failed(let error):
                complete("\(error)")
            case .cancelled:
                complete(nil)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + max(0.5, resolveTimeout)) { complete("timeout") }
    }

    private static func ipv4Endpoint(_ endpoint: NWEndpoint?) -> (host: String, port: UInt16)? {
        guard case .hostPort(let host, let port) = endpoint,
              case .ipv4(let address) = host else { return nil }
        return (String(describing: address), port.rawValue)
    }

    private func resolveEnded(_ key: String) {
        lock.lock()
        resolving[key] = nil
        let ready = collectionWindowEnded && resolving.isEmpty
        lock.unlock()
        if ready { finish(reason: "found") }
    }

    private func endCollectionWindow() {
        lock.lock()
        collectionWindowEnded = true
        let ready = resolving.isEmpty
        lock.unlock()
        if ready { finish(reason: "found") }
    }

    private func accept(_ endpoint: DiscoveredDash, source: String) {
        guard policy.allows(endpoint.host) else { return }
        lock.lock()
        guard !finished, !found.contains(where: { $0.host == endpoint.host && $0.port == endpoint.port })
            else { lock.unlock(); return }
        let isFirst = found.isEmpty
        found.append(endpoint)
        lock.unlock()
        let package = Self.txtValue(endpoint.txt, "packagename")
            ?? Self.txtValue(endpoint.txt, "packageName")
            ?? Self.txtValue(endpoint.txt, "package")
        Log.i("DISC", "[DISC] NSD → \(endpoint.host):\(endpoint.port)\(package.map { " pkg=\($0)" } ?? "") (\(source))")
        guard isFirst else { return }
        if collectionGrace == 0 {
            finish(reason: "found")
        } else {
            queue.asyncAfter(deadline: .now() + collectionGrace) { [weak self] in
                self?.endCollectionWindow()
            }
        }
    }

    private func finish(reason: String) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let result = found
        let continuation = self.continuation
        self.continuation = nil
        let currentBrowser = browser
        browser = nil
        let connections = Array(resolving.values)
        resolving.removeAll()
        lock.unlock()

        currentBrowser?.cancel()
        connections.forEach { $0.cancel() }
        if result.isEmpty, reason == "timeout" {
            Log.i("DISC", "[DISC] Bonjour timed out / no usable in-subnet EasyConn advertisement")
        }
        continuation?.resume(returning: result)
    }
}

private final class CompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !completed else { return false }
        completed = true
        return true
    }
}
#endif
