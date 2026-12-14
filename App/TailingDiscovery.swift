import Foundation
#if canImport(DerPlayCore)
import DerPlayCore
#endif
#if canImport(Darwin)
import Darwin
#endif

enum TailingDiscovery {
    static let savedAddressKey = "zeehoLastDiscoveredAddress"

    static func candidates(localIP: String, netmask: String, previousIP: String?) -> [String] {
        DeviceDiscovery.candidates(localIP: localIP, netmask: netmask, previousIP: previousIP)
    }

    #if canImport(Darwin)
    private static func netmask(localIP: String) -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  let mask = entry.pointee.ifa_netmask,
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            guard DeviceDiscovery.text(ip) == localIP else { continue }
            return mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                DeviceDiscovery.text(UInt32(bigEndian: $0.pointee.sin_addr.s_addr))
            }
        }
        return nil
    }

    static func isOnSameSubnet(localIP: String, peerIP: String) -> Bool {
        guard let mask = netmask(localIP: localIP) else { return false }
        return DeviceDiscovery.isOnSameSubnet(localIP: localIP, peerIP: peerIP, netmask: mask)
    }

    static func autoStartCandidates(localIP: String) -> [String] {
        guard let mask = netmask(localIP: localIP) else { return [] }
        return Array(candidates(localIP: localIP, netmask: mask,
                                previousIP: UserDefaults.standard.string(forKey: savedAddressKey)).prefix(2))
    }

    static func connect(localIP: String, port: UInt16,
                        track: @escaping (TailingSocket) throws -> TailingSocket,
                        check: @escaping () throws -> Void) throws -> (address: String, socket: TailingSocket) {
        guard let mask = netmask(localIP: localIP) else {
            throw TailingError.protocolFailure("无法读取当前 Wi-Fi 子网，请连接仪表 Wi-Fi，或关闭自动查找并填写仪表 IP")
        }
        let addresses = candidates(localIP: localIP, netmask: mask,
                                   previousIP: UserDefaults.standard.string(forKey: savedAddressKey))
        // Unicast TCP avoids relying on a multicast entitlement for discovery.
        if let result = try OrderedDeviceProbe.first(addresses: addresses, check: check,
            open: { try track(TailingSocket.create()) },
            connect: { socket, address in
                try socket.connect(localIP: localIP, remoteIP: address, port: port, timeout: 0.4)
            }, close: { $0.close() }) { return result }
        throw TailingError.timeout("自动查找未发现仪表，请确认已连接仪表 Wi-Fi 并开启 MotoPlay 投屏，或关闭自动查找后填写仪表 IP")
    }

    #endif
}
