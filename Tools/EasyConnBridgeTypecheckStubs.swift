// Minimal app-owned value-type stubs for cross-platform type-checking of the bridge adapter.
// The production app supplies these from TailingProtocol.swift / PxcConnection.swift.
import Foundation

struct TailingPhoneInfo { var model: String = "iPhone" }
enum TailingError: Error { case closed, protocolFailure(String), timeout(String) }
enum LogRedactor { static func redact(_ value: String) -> String { value } }
enum PxcConnection {
    struct MediaSize {
        let width: Int
        let height: Int
        let fps: Int
        init(width: Int, height: Int, fps: Int) { self.width = width; self.height = height; self.fps = fps }
    }
}
