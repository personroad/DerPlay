// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Explicitly scoped geometry, in a single declared pixel coordinate space.
/// Unknown measurements stay unknown; a mode policy may supply a separate value.
enum ModeRegionGeometry {
    enum Origin: String, Codable { case measured, negotiated, configured, fallback }
    struct Region: Equatable, Codable {
        let x: Int; let y: Int; let width: Int; let height: Int
        var valid: Bool {
            (0...16384).contains(x) && (0...16384).contains(y) &&
            (1...16384).contains(width) && (1...16384).contains(height) &&
            x + width <= 16384 && y + height <= 16384
        }
        func contains(_ other: Region) -> Bool {
            valid && other.valid && other.x >= x && other.y >= y &&
            other.x + other.width <= x + width && other.y + other.height <= y + height
        }
        var fields: [String: Int] {
            ["originXPixels": x, "originYPixels": y, "widthPixels": width, "heightPixels": height]
        }
    }
    struct Evidence: Equatable, Codable {
        let region: Region
        let origin: Origin
    }
    struct Regions: Equatable, Codable {
        var canvas: Evidence? = nil
        var safe: Evidence? = nil
        var operation: Evidence? = nil
        var valid: Bool {
            let values = [canvas, safe, operation].compactMap { $0?.region }
            guard values.allSatisfy({ $0.valid }) else { return false }
            guard let canvas = canvas?.region else { return values.isEmpty }
            return canvas.x == 0 && canvas.y == 0 && values.allSatisfy { canvas.contains($0) }
        }
    }
    /// Separate explicit overrides, never written back into measured evidence.
    struct Policy: Equatable, Codable {
        var canvas: Region? = nil
        var safe: Region? = nil
        var operation: Region? = nil
        var drawOutsideSafeArea: Bool = true
        func resolve(_ observed: Regions) -> Regions? {
            guard observed.valid else { return nil }
            let result = Regions(canvas: canvas.map { Evidence(region: $0, origin: .configured) } ?? observed.canvas,
                                 safe: safe.map { Evidence(region: $0, origin: .configured) } ?? observed.safe,
                                 operation: operation.map { Evidence(region: $0, origin: .configured) } ?? observed.operation)
            return result.valid ? result : nil
        }
    }
    /// Mode definitions are persisted separately from observations and session state.
    /// A missing canvas override permits a safe/operation definition to be checked
    /// against the actual canvas when a session is prepared.
    struct Definitions: Equatable, Codable {
        var protocolPolicy: Policy = .init()
        var localPolicy: Policy = .init()
        private func wellFormed(_ policy: Policy) -> Bool {
            let regions = [policy.canvas, policy.safe, policy.operation].compactMap { $0 }
            guard regions.allSatisfy({ $0.valid }) else { return false }
            if let canvas = policy.canvas {
                return canvas.x == 0 && canvas.y == 0 && regions.allSatisfy { canvas.contains($0) }
            }
            return true
        }
        var valid: Bool { wellFormed(protocolPolicy) && wellFormed(localPolicy) }
        func snapshot(observed: Regions) -> Snapshot? {
            guard valid, observed.valid else { return nil }
            let result = Snapshot(observed: observed, protocolPolicy: protocolPolicy, localPolicy: localPolicy)
            guard result.protocolRegions != nil, result.localRegions != nil else { return nil }
            return result
        }
    }
    /// One independent user definition per canonical mode key. No implicit default
    /// or migration across modes, no persistence of observations or credentials.
    struct DefinitionStore {
        enum ReadResult: Equatable { case absent, invalid, defined(Definitions) }
        let defaults: UserDefaults
        init(defaults: UserDefaults = .standard) { self.defaults = defaults }
        private func key(_ mode: String) -> String? {
            guard !mode.isEmpty, mode.utf8.count <= 128,
                  mode.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
            return "derplay.regionDefinitions.v1.\(mode)"
        }
        func read(mode: String) -> ReadResult {
            guard let key = key(mode) else { return .invalid }
            guard let raw = defaults.object(forKey: key) else { return .absent }
            guard let data = raw as? Data,
                  let definition = try? JSONDecoder().decode(Definitions.self, from: data),
                  definition.valid else { return .invalid }
            return .defined(definition)
        }
        @discardableResult func save(_ definition: Definitions, mode: String) -> Bool {
            guard let key = key(mode), definition.valid,
                  let encoded = try? JSONEncoder().encode(definition) else { return false }
            defaults.set(encoded, forKey: key)
            return true
        }
        @discardableResult func remove(mode: String) -> Bool {
            guard let key = key(mode) else { return false }
            defaults.removeObject(forKey: key)
            return true
        }
    }
    struct Scope: Hashable, Codable {
        let mode: String
        let session: UUID
    }
    struct Snapshot: Equatable, Codable {
        let observed: Regions
        let protocolPolicy: Policy
        let localPolicy: Policy
        var protocolRegions: Regions? { protocolPolicy.resolve(observed) }
        var localRegions: Regions? { localPolicy.resolve(observed) }
    }
    /// Value storage has no implicit cross-mode/session fallback.
    struct Store {
        private var entries: [Scope: Snapshot] = [:]
        mutating func set(_ value: Snapshot, for scope: Scope) -> Bool {
            guard !scope.mode.isEmpty, value.protocolRegions != nil, value.localRegions != nil else { return false }
            entries[scope] = value
            return true
        }
        func get(_ scope: Scope) -> Snapshot? { entries[scope] }
        mutating func remove(_ scope: Scope) { entries.removeValue(forKey: scope) }
    }
    /// Candidate mapping for known wire fields only. Operation is deliberately
    /// not serialized as an invented CarPlay key. Requires a known safe region.
    static func carPlayViewArea(_ snapshot: Snapshot) -> [String: Any]? {
        guard let regions = snapshot.protocolRegions,
              let canvas = regions.canvas?.region, let safe = regions.safe?.region else { return nil }
        var area: [String: Any] = canvas.fields
        var safeFields: [String: Any] = safe.fields
        safeFields["drawUIOutsideSafeArea"] = snapshot.protocolPolicy.drawOutsideSafeArea
        area["safeArea"] = safeFields
        return area
    }
}
