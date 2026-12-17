// SPDX-License-Identifier: GPL-3.0-or-later
// External executable: imports the independently linked native provider, not
// the app's concrete engine or any of its source files.
import Foundation
import Network
import MachO
import CarWithinNativeUnit
import DerPlayNativeBoundary
import DerPlayCore
import DerPlayIntegrationContracts

@main struct NativeConsumer {
    private final class Resources {}
    private typealias Runtime = DerPlayRuntime<NWConnection, ReceiverControlSession, ReceiverProjectionSource, String, Resources>
    static func main() throws {
        // The binary revision cycle loads this very same consumer executable
        // with each independently built provider. Check dyld's actual image,
        // not just the filename of the library copied into the staging folder.
        if let expected = ProcessInfo.processInfo.environment["DERPLAY_EXPECTED_PROVIDER_LIBRARY"] {
            let target = URL(fileURLWithPath: expected).resolvingSymlinksInPath()
            let images = (0..<_dyld_image_count()).compactMap { index -> URL? in
                guard let name = _dyld_get_image_name(index) else { return nil }
                return URL(fileURLWithPath: String(cString: name)).resolvingSymlinksInPath()
            }
            for name in ["libCarWithinNativeUnit.dylib", "libDerPlayNativeBoundary.dylib", "libDerPlayIntegrationContracts.dylib"] {
                let required = target.deletingLastPathComponent().appendingPathComponent(name).path
                let matches = images.filter { $0.lastPathComponent == name }.map(\.path)
                precondition(matches == [required], "wrong or duplicate native library image: \(matches)")
            }
            print("PASS: expected provider image loaded")
        }
        let view: [String: Any] = ["widthPixels": 800, "heightPixels": 480,
            "originXPixels": 0, "originYPixels": 0]
        let primaryOnly = CarWithinInfoEntry.build(width: 800, height: 480,
            widthPhysicalMM: 200, maxFPS: 30, audioEnabled: false,
            deviceID: "00:11:22:33:44:55", name: "DerPlay native acceptance",
            rightHandDrive: false, hevc: false, oemIconPNG: nil,
            oemIconLabel: "DerPlay", view: view)
        precondition((primaryOnly["displays"] as? [[String: Any]])?.count == 1,
                     "secondary map must remain opt-in")
        let fields = CarWithinInfoEntry.build(width: 800, height: 480,
            widthPhysicalMM: 200, maxFPS: 30, audioEnabled: false,
            deviceID: "00:11:22:33:44:55", name: "DerPlay native acceptance",
            rightHandDrive: false, hevc: false, oemIconPNG: nil,
            oemIconLabel: "DerPlay", view: view, externalMapEnabled: true)
        let displays = fields["displays"] as? [[String: Any]] ?? []
        precondition(displays.count == 2 && (displays[0]["type"] as? Int) == 110 &&
                     (displays[1]["type"] as? Int) == 111 && (displays[1]["primaryInputDevice"] as? Int) == 0,
                     "independent Build28 declaration must retain primary and noninteractive map")
        let body = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        let evidence = CarWithinInfoEntry.declarationEvidence(body)
        precondition(evidence.contains("800,480"), "actual provider did not serialize the expected canvas")
        let queue = DispatchQueue(label: "DerPlay.native.acceptance")
        let runtime = Runtime(maximumConnections: 1, outputs: OutputLifecycle(resources: Resources(), startupOrder: [], shutdownOrder: [], shutdownActions: [:]))
        func makeSource() -> ReceiverProjectionSource {
            CarWithinProviderEntry.make(queue: queue,
                name: "DerPlay native acceptance", deviceID: "00:11:22:33:44:55",
                port: 0, discoveryType: "_derplay._tcp.", audioEnabled: false,
                width: 800, height: 480, maxFPS: 30, hevc: false, codecName: "H.264",
                tracksOpeningPicture: true, useUptimeClock: true, makeInfo: { (body, evidence) })
        }
        func stop() {
            queue.sync {
                runtime.stop(cancelListener: { $0.stop() }, resetBeforeOutputs: {}, resetAfterOutputs: {},
                             cancelConnection: { $0.cancel() }, stopSession: { $0.stopMedia() })
            }
        }
        defer { stop() }
        let first = makeSource()
        let second = makeSource()
        for source in [first, second] {
            precondition(source.descriptor.id == "carwithin" && source.descriptor.sdkMajor == 1)
            precondition(source.implementation.requiresAccessoryIdentity)
            var readyPort: UInt16?
            var failure: String?
            try queue.sync {
                try runtime.installSource(source)
                let run = runtime.generation
                source.implementation.start(advertise: false,
                    isCurrent: { runtime.isCurrent(run) && runtime.isSourceCurrent(source) },
                    log: { _ in }, mainLog: { _ in },
                    onReady: { port in DispatchQueue.main.async { readyPort = port } },
                    onFailure: { message in DispatchQueue.main.async { failure = message } },
                    onConnection: { connection in connection.cancel() })
            }
            let deadline = Date().addingTimeInterval(10)
            while readyPort == nil && failure == nil && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            precondition(failure == nil && (readyPort ?? 0) > 0,
                         "native provider listener did not start: \(failure ?? "timeout")")
            queue.sync { precondition(runtime.sourceDescriptor == source.descriptor && runtime.isSourceCurrent(source)) }
            stop()
            queue.sync { precondition(runtime.sourceDescriptor == nil && !runtime.isSourceCurrent(source)) }
        }
        queue.sync { precondition(!runtime.isSourceCurrent(first) && !runtime.isSourceCurrent(second)) }
        print("PASS: externally linked actual CarWithin provider, opt-in Build28 dual-display declaration and two non-advertised listener lifetimes under actual Core registration")
    }
}
