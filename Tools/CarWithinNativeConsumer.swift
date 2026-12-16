// SPDX-License-Identifier: GPL-3.0-or-later
// External executable: imports the independently linked native provider, not
// the app's concrete engine or any of its source files.
import Foundation
import Network
import CarWithinNativeUnit

@main struct NativeConsumer {
    static func main() throws {
        let view: [String: Any] = ["widthPixels": 800, "heightPixels": 480,
            "originXPixels": 0, "originYPixels": 0]
        let fields = CarWithinInfoEntry.build(width: 800, height: 480,
            widthPhysicalMM: 200, maxFPS: 30, audioEnabled: false,
            deviceID: "00:11:22:33:44:55", name: "DerPlay native acceptance",
            rightHandDrive: false, hevc: false, oemIconPNG: nil,
            oemIconLabel: "DerPlay", view: view)
        let body = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        let evidence = CarWithinInfoEntry.declarationEvidence(body)
        precondition(evidence.contains("800,480"), "actual provider did not serialize the expected canvas")
        let queue = DispatchQueue(label: "DerPlay.native.acceptance")
        let source = CarWithinProviderEntry.make(queue: queue,
            name: "DerPlay native acceptance", deviceID: "00:11:22:33:44:55",
            port: 0, discoveryType: "_derplay._tcp.", audioEnabled: false,
            width: 800, height: 480, maxFPS: 30, hevc: false, codecName: "H.264",
            tracksOpeningPicture: false, makeInfo: { (body, evidence) })
        precondition(source.descriptor.id == "carwithin" && source.descriptor.sdkMajor == 1)
        var current = true // confined to the provider owner queue
        var readyPort: UInt16?
        var failure: String?
        queue.sync {
            source.implementation.start(advertise: false, isCurrent: { current },
                log: { _ in }, mainLog: { _ in },
                onReady: { port in DispatchQueue.main.async { readyPort = port } },
                onFailure: { message in DispatchQueue.main.async { failure = message } },
                onConnection: { connection in connection.cancel() })
        }
        defer { queue.sync { current = false; source.stop() } }
        // Listener readiness is delivered on the main queue. No Bonjour,
        // external device, credentials or media capture are required.
        let deadline = Date().addingTimeInterval(10)
        while readyPort == nil && failure == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(failure == nil && (readyPort ?? 0) > 0,
                     "native provider listener did not start: \(failure ?? "timeout")")
        print("PASS: externally linked actual CarWithin provider, /info declaration and non-advertised listener startup/stop")
    }
}
