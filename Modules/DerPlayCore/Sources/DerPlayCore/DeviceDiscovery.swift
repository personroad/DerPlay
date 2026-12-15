import Foundation

/// Existing Tailing/Zeeho discovery policy, independent of socket and interface implementations.
/// Retains saved-address priority and the bounded /24 sweep within the actual subnet.
public enum DeviceDiscovery {
    public static func candidates(localIP: String, netmask: String, previousIP: String?) -> [String] {
        guard let ip = number(localIP), let mask = number(netmask), mask > 0,
              mask != UInt32.max else { return [] }
        let hostMask = ~mask
        guard hostMask & (hostMask + 1) == 0 else { return [] }
        let network = ip & mask, broadcast = network | hostMask
        let scanMask = max(mask, 0xffff_ff00)
        let scanNetwork = ip & scanMask, scanBroadcast = scanNetwork | ~scanMask
        let first = hostMask == 1 ? network : network + 1
        let last = hostMask == 1 ? broadcast : broadcast - 1
        var addresses: [UInt32] = []
        var seen = Set<UInt32>()
        func add(_ candidate: UInt32) {
            guard candidate >= first, candidate <= last, candidate != ip,
                  seen.insert(candidate).inserted else { return }
            addresses.append(candidate)
        }
        if let previousIP, let previous = number(previousIP) { add(previous) }
        add(first)
        add(scanNetwork + 1)
        if scanBroadcast > scanNetwork { add(scanBroadcast - 1) }
        add(last)
        let scanFirst = hostMask == 1 ? scanNetwork : scanNetwork + 1
        let scanLast = hostMask == 1 ? scanBroadcast : scanBroadcast - 1
        if scanFirst <= scanLast {
            for candidate in scanFirst...scanLast { add(candidate) }
        }
        return addresses.map(text)
    }

    /// Saved valid addresses win; an eligible discovery hint is tried first,
    /// preserving the normal bounded scan (including when the hint is outside its /24).
    /// The concrete discovery provider supplies a hint lazily and may cancel by throwing.
    public static func prioritizedCandidates(localIP: String, netmask: String, savedIP: String?,
                                             preferDiscovery: Bool, discoveryHint: () throws -> String?) rethrows -> [String] {
        let normal = candidates(localIP: localIP, netmask: netmask, previousIP: savedIP)
        guard !normal.isEmpty, preferDiscovery, normal.first != savedIP,
              let hint = try discoveryHint(),
              candidates(localIP: localIP, netmask: netmask, previousIP: hint).first == hint else { return normal }
        return candidates(localIP: localIP, netmask: netmask, previousIP: hint)
    }

    private static func number(_ address: String) -> UInt32? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let byte = UInt8(part) else { return nil }
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    public static func text(_ value: UInt32) -> String {
        "\(value >> 24).\((value >> 16) & 255).\((value >> 8) & 255).\(value & 255)"
    }

    public static func isOnSameSubnet(localIP: String, peerIP: String, netmask: String) -> Bool {
        guard let mask = number(netmask), mask > 0,
              let local = number(localIP), let peer = number(peerIP) else { return false }
        return local & mask == peer & mask
    }
}

/// Executes the existing ordered batches, even when worker completion order differs.
/// Called on the protocol's worker, never main. Successful losers and cancelled
/// results are closed before returning. The concrete provider owns socket creation.
public enum OrderedDeviceProbe {
    public static func first<Connection>(addresses: [String],
        check: @escaping () throws -> Void,
        open: @escaping () throws -> Connection,
        connect: @escaping (Connection, String) throws -> Void,
        close: @escaping (Connection) -> Void) throws -> (address: String, socket: Connection)? {
        for start in stride(from: 0, to: addresses.count, by: 16) {
            try check()
            let batch = addresses[start..<min(start + 16, addresses.count)]
            let results = Connections<Connection>()
            let group = DispatchGroup()
            for address in batch {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { group.leave() }
                    var socket: Connection?
                    do {
                        try check()
                        let next = try open(); socket = next
                        try connect(next, address)
                        try check()
                        results.add(address: address, socket: next)
                    } catch { if let socket { close(socket) } }
                }
            }
            group.wait()
            let connected = results.take()
            do { try check() }
            catch { connected.forEach { close($0.socket) }; throw error }
            for address in batch {
                if let selected = connected.first(where: { $0.address == address }) {
                    connected.filter { $0.address != address }.forEach { close($0.socket) }
                    return selected
                }
            }
        }
        return nil
    }
    private final class Connections<Connection>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [(address: String, socket: Connection)] = []
        func add(address: String, socket: Connection) {
            lock.lock(); defer { lock.unlock() }; values.append((address, socket))
        }
        func take() -> [(address: String, socket: Connection)] {
            lock.lock(); defer { lock.unlock() }
            let result = values; values.removeAll(); return result
        }
    }
}
