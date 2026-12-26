import Foundation
import DerPlayEasyConnCore

// Only the app's value types are reproduced; bridge, signer, protocol, sockets and engine are production code.
struct TailingPhoneInfo { let model = "iPhone" }
private enum Failure: Error { case check(String) }
private func expect(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
    guard try condition() else { throw Failure.check(label) }
    print("PASS " + label)
}
private final class TouchRecorder: @unchecked Sendable {
    private let condition = NSCondition()
    private var values: [([EasyConnNormalizedTouch], VideoCanvas)] = []
    func append(_ contacts: [EasyConnNormalizedTouch], canvas: VideoCanvas) {
        condition.lock(); values.append((contacts, canvas)); condition.broadcast(); condition.unlock()
    }
    func waitFor(_ count: Int, timeout: TimeInterval) -> [([EasyConnNormalizedTouch], VideoCanvas)]? {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while values.count < count {
            if !condition.wait(until: deadline) { return nil }
        }
        return values
    }
}
private final class ResultBox: @unchecked Sendable {
    let lock = NSLock(); var error: Error?
    func set(_ value: Error) { lock.lock(); error = value; lock.unlock() }
    func check() throws { lock.lock(); defer { lock.unlock() }; if let error { throw error } }
}
@main struct EasyConnBridgeSmoke {
    static func readControl(_ socket: TailingSocket, expected: UInt32) throws -> TailingProtocol.Control {
        for _ in 0..<20 {
            let frame = try TailingProtocol.readControl { try socket.readExactly($0, timeout: 5) }
            if frame.command == 0x70000000 {
                try socket.write(TailingProtocol.control(0x70000001)); continue
            }
            try expect(frame.command == expected, String(format: "control reply 0x%08x", expected))
            return frame
        }
        throw Failure.check("too many heartbeats")
    }
    static func readMedia(_ socket: TailingSocket, expected: UInt16) throws -> Data {
        let header = try socket.readExactly(8, timeout: 5)
        try expect(header.uint16LE(0) == expected && header.uint32LE(4) == 0, "media reply \(expected), legacy zero token")
        return try socket.readExactly(Int(header.uint16LE(2)), timeout: 5)
    }
    static func main() throws {
        setbuf(stdout, nil)
        // Hard overall timeout also catches accidental deadlock in start/stop, not merely network reads.
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) { fputs("FAIL adapter timeout\n", stderr); exit(2) }
        for round in 1...4 {
            try runRound(requestedWidth: 2016, requestedHeight: 756, expectedWidth: 2016, expectedHeight: 752)
            print("PASS reconnect round \(round): fresh handshake, canvas, frame bytes and port release")
        }
        try runRound(requestedWidth: 1080, requestedHeight: 2340, expectedWidth: 1072, expectedHeight: 2336,
                     coldStart: true)
        print("PASS portrait PXC negotiation 1080×2340 → 1072×2336 passes the production bridge validator")
        try cancelDuringProbe()
    }
    static func cancelDuringProbe() throws {
        var timings = LinkTimings()
        timings.gatewayProbeAttempts = 1; timings.fallbackGatewayProbeAttempts = 0
        timings.probeConnectTimeout = 0.1; timings.probeReadTimeout = 0.1; timings.probeRetryUnit = 0.01
        timings.bonjourBrowseTimeout = 0.1; timings.portScanRange = 10931...10931
        timings.portScanConnectTimeout = 0.1; timings.scannedPortProbeAttempts = 1
        var options = LinkOptions(); options.timings = timings
        let bridge = EasyConnPxcBridge(localIP: "127.0.0.1", targetIP: "127.0.0.2",
            phone: TailingPhoneInfo(), automaticProfile: true, linkOptions: options, allowLoopbackForTesting: true,
            log: { print($0) })
        let finished = DispatchSemaphore(value: 0), result = ResultBox()
        DispatchQueue.global().async {
            defer { finished.signal() }
            do { try bridge.start(); result.set(Failure.check("unavailable dash unexpectedly connected")) }
            catch TailingError.closed { }
            catch { result.set(error) }
        }
        Thread.sleep(forTimeInterval: 0.15)
        bridge.close()
        try expect(finished.wait(timeout: .now() + 3) == .success, "stop interrupts unavailable-dash probe")
        try result.check()
        try runRound(requestedWidth: 2016, requestedHeight: 756, expectedWidth: 2016, expectedHeight: 752)
        print("PASS cancellation during probe followed by real TCP reconnect")
    }
    static func runRound(requestedWidth: Int, requestedHeight: Int, expectedWidth: Int, expectedHeight: Int,
                         coldStart: Bool = false) throws {
        let phoneIP = "127.0.0.1", dashIP = "127.0.0.2"
        let server = try POSIXNetworkProvider(options: .init(bindHost: dashIP)).openListener(port: 10931)
        defer { server.close() }
        let result = ResultBox(), finished = DispatchSemaphore(value: 0)
        let frame = Data([0,0,0,1,0x65,0x88,0x84,0x21])
        let placeholder = Data([0,0,0,1,0x65,0x55])
        let placeholderReceived = DispatchSemaphore(value: 0)
        Task.detached {
            defer { finished.signal() }
            do {
                // OpenCfMoto first TCP-connects to nearby ports to identify open listeners.
                // Ignore those empty preflight connections and wait for the actual PXC probe frame.
                var probe: (any ByteStream)?
                var head = Data()
                for _ in 0..<3 {
                    let candidate = try await server.accept()
                    do {
                        let candidateHead = try await candidate.read(exactly: 16)
                        if candidateHead.uint32LE(0) == 0x70000010 {
                            probe = candidate; head = candidateHead; break
                        }
                    } catch {
                        print("Simulator ignored OpenCfMoto port-scan preflight")
                    }
                    candidate.close()
                }
                guard let probe else { throw Failure.check("PXC probe did not follow port-scan preflight") }
                print("Simulator accepted PXC probe from \(probe.remoteEndpoint) on 10931")
                defer { probe.close() }
                let payload = try await probe.read(exactly: Int(head.uint32LE(4)) - 16)
                let request = TailingProtocol.Control(command: head.uint32LE(0), identifier: head.uint32LE(12), payload: payload)
                let object = try TailingProtocol.object(request.payload)
                try expect(request.command == 0x70000010 && object["phoneType"] as? String == "Android" &&
                           object["packageName"] as? String == "com.cfmoto.cfmotointernational", "legacy probe + custom port")
                try await probe.write(TailingProtocol.control(0x70000011, payload: Data("{\"status\":true}".utf8)))
                let ctrl = try TailingSocket.create()
                try ctrl.connect(localIP: dashIP, remoteIP: phoneIP, port: 10922)
                defer { ctrl.close() }
                try ctrl.write(TailingProtocol.control(0x10000))
                _ = try readControl(ctrl, expected: 0x10001)
                let info: [String: Any] = ["HUID":"TEST552X", "HUName":"RFKJ03-3320", "channel":"37603",
                    "sdkVersion":"0.9.21", "pxcVersion":"1.0.2", "package_name":"linux_no_package", "supportScreenTouch":false]
                try ctrl.write(TailingProtocol.control(0x10010, payload: TailingProtocol.json(info)))
                let reply = try TailingProtocol.object(readControl(ctrl, expected: 0x10011).payload)
                try expect(reply["phoneOs"] as? String == "Android" && reply["versionCode"] as? Int == 126, "legacy CLIENT_INFO identity")
                try expect((reply["pubkey"] as? String)?.count == 216 && (reply["encryptedHUID"] as? String)?.count == 172, "RSA-1024 wire field sizes")
                try ctrl.write(TailingProtocol.control(0x10040))
                _ = try readControl(ctrl, expected: 0x10041)
                try ctrl.write(TailingProtocol.control(0x10450))
                try expect(readControl(ctrl, expected: 0x10451).payload.isEmpty, "HU_QUERY_TIME empty acknowledgment")
                try ctrl.write(TailingProtocol.control(0x103e0, payload: Data("{\"sn\":\"TEST\"}".utf8)))
                _ = try readControl(ctrl, expected: 0x103e1)
                _ = try readControl(ctrl, expected: 0x201c0)
                let media = try TailingSocket.create(), video = try TailingSocket.create()
                defer { media.close(); video.close() }
                try media.connect(localIP: dashIP, remoteIP: phoneIP, port: 10921)
                try video.connect(localIP: dashIP, remoteIP: phoneIP, port: 10920)
                var capture = Data(); capture.appendLE(UInt16(requestedWidth)); capture.appendLE(UInt16(requestedHeight))
                capture.appendLE(UInt32(30)); capture.appendLE(UInt32(2))
                try media.write(TailingProtocol.auxiliary(16, token: 123, payload: capture))
                let config = try readMedia(media, expected: 17)
                try expect(config.uint16LE(4) == expectedWidth && config.uint16LE(6) == expectedHeight,
                           "PXC request \(requestedWidth)x\(requestedHeight) rounded to \(expectedWidth)x\(expectedHeight)")
                // Exercise 128 instead of only 112: the old path did not handle it.
                try video.write(TailingProtocol.auxiliary(128, token: 456))
                _ = try readMedia(video, expected: 129)
                // OpenCfMoto emits normalized touch snapshots; UP must become an empty HID release.
                let centerX = expectedWidth / 2, centerY = expectedHeight / 2
                try media.write(TailingProtocol.auxiliary(32, payload: PxcTouchFrame(rawAction: 2, x: centerX, y: centerY, pointerId: 4).encodedBody()))
                try media.write(TailingProtocol.auxiliary(32, payload: PxcTouchFrame(rawAction: 1, x: centerX, y: centerY, pointerId: 4).encodedBody()))
                if coldStart {
                    try video.write(TailingProtocol.auxiliary(114))
                    let size = try video.readExactly(4).uint32LE(0)
                    try expect(size == UInt32(placeholder.count) && video.readExactly(Int(size)) == placeholder,
                               "first pull receives the startup picture before source frames exist")
                    placeholderReceived.signal()
                }
                for channel in [video, media, video] {
                    try channel.write(TailingProtocol.auxiliary(114))
                    let size = try channel.readExactly(4).uint32LE(0)
                    try expect(size == UInt32(frame.count), "pull replied on requesting socket")
                    try expect(channel.readExactly(Int(size)) == frame, "Annex B bytes reach simulated instrument")
                }
            } catch { print("FAIL simulator: \(error)"); result.set(error) }
        }
        var timings = LinkTimings()
        timings.gatewayProbeAttempts = 1; timings.fallbackGatewayProbeAttempts = 0
        timings.probeConnectTimeout = 0.1; timings.probeReadTimeout = 0.1; timings.probeRetryUnit = 0.01
        timings.bonjourBrowseTimeout = 0.1; timings.portScanRange = 10931...10931
        timings.portScanConnectTimeout = 0.1; timings.scannedPortProbeAttempts = 1
        var options = LinkOptions(); options.timings = timings
        let touchRecorder = TouchRecorder()
        let startupPicture: (@Sendable (Int, Int) -> Data?)?
        if coldStart {
            startupPicture = { width, height in
                width == expectedWidth && height == expectedHeight ? placeholder : nil
            }
        } else {
            startupPicture = nil
        }
        let bridge = EasyConnPxcBridge(localIP: phoneIP, targetIP: dashIP,
            phone: TailingPhoneInfo(), automaticProfile: true, linkOptions: options, allowLoopbackForTesting: true,
            startupPicture: startupPicture,
            onTouches: { contacts, canvas in touchRecorder.append(contacts, canvas: canvas) }, log: { print($0) })
        defer { bridge.close() }
        try bridge.start()
        try expect(bridge.mediaSize.width == expectedWidth && bridge.mediaSize.height == expectedHeight,
                   "bridge accepts negotiated canvas \(expectedWidth)x\(expectedHeight)")
        guard let touchUpdates = touchRecorder.waitFor(2, timeout: 2) else {
            throw Failure.check("OpenCfMoto touch down/up did not reach the app bridge")
        }
        try expect(touchUpdates[0].0.count == 1 && touchUpdates[0].0[0].id == 4
                   && abs(touchUpdates[0].0[0].x - 0.5) < 0.002
                   && abs(touchUpdates[0].0[0].y - 0.5) < 0.002, "touch DOWN maps canvas pixels to normalized CarPlay coordinates")
        try expect(touchUpdates[1].0.isEmpty, "touch UP emits an empty snapshot for HID release")
        if coldStart {
            try expect(placeholderReceived.wait(timeout: .now() + 5) == .success && !bridge.hasWrittenVideo,
                       "startup picture does not count as live video")
        }
        for _ in 0..<3 {
            let revision = try bridge.waitForMediaPull()
            if coldStart {
                try expect(bridge.sendH264(frame, keyframe: true, revision: revision - 1) == false,
                           "a frame from an older media revision is rejected")
            }
            try expect(try bridge.sendH264(frame, keyframe: true, revision: revision), "live frame submitted for current pull")
        }
        try expect(finished.wait(timeout: .now() + 8) == .success, "simulated instrument completed")
        try result.check()
        bridge.close()
        for port in [UInt16(10920),10921,10922] {
            let rebound = try TailingSocket.listening(localIP: phoneIP, port: port)
            rebound.close()
        }
        try expect(true, "stop releases all three listener ports")
        do { try bridge.waitForH264Request(); throw Failure.check("closed wait succeeded") }
        catch TailingError.closed { print("PASS cancellation wakes producer") }
        print("PASS real EasyConn adapter/engine TCP transcript (not a physical display test)")
    }
}
