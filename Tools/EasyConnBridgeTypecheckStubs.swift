// Minimal app-owned value-type stubs for cross-platform type-checking of the bridge adapter.
// The production app supplies these from TailingProtocol.swift.
import Foundation

struct TailingPhoneInfo { var model: String = "iPhone" }
enum TailingError: Error { case closed, protocolFailure(String), timeout(String) }
enum LogRedactor { static func redact(_ value: String) -> String { value } }
