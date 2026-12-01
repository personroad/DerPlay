// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Explicit per-mode edits. Empty input clears only the selected override.
enum CarPlayGeometryEditor {
    typealias S = CarPlayGeometrySession
    typealias G = CarPlayDisplayGeometry
    enum Field: String, CaseIterable { case display, viewArea, safeArea }
    enum EditError: Error { case invalidInput, invalidDefinition }
    static func text(_ r: G.Rect?) -> String {
        guard let r else { return "" }
        return "\(r.x),\(r.y),\(r.width),\(r.height)"
    }
    static func rect(_ field: Field, _ policy: G.Policy) -> G.Rect? {
        switch field { case .display: return policy.display; case .viewArea: return policy.viewArea; case .safeArea: return policy.safeArea }
    }
    static func parse(_ input: String) throws -> G.Rect? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, numbers.count == 4 else { throw EditError.invalidInput }
        let r = G.Rect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        guard r.valid else { throw EditError.invalidInput }
        return r
    }
    static func replaceProtocol(_ d: S.Definition, display: String, viewArea: String, safeArea: String, drawOutside: String) throws -> S.Definition {
        var next = d
        next.protocolPolicy.display = try parse(display)
        next.protocolPolicy.viewArea = try parse(viewArea)
        next.protocolPolicy.safeArea = try parse(safeArea)
        switch drawOutside.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "": next.protocolPolicy.drawOutsideSafeArea = nil
        case "1": next.protocolPolicy.drawOutsideSafeArea = true
        case "0": next.protocolPolicy.drawOutsideSafeArea = false
        default: throw EditError.invalidInput
        }
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }
}
