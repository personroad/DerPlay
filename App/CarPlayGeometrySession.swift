// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Independent per-mode official geometry preferences. No migration from legacy
/// operation/canvas and no automatic changes to the negotiated stream.
enum CarPlayGeometrySession {
    typealias G = CarPlayDisplayGeometry
    struct Definition: Codable, Equatable {
        var protocolPolicy: G.Policy = .init()
        var localPolicy: G.Policy = .init()
        var layout: G.Layout = .full
        var localPixels: Int = 0
        var valid: Bool {
            func validPolicy(_ p: G.Policy) -> Bool {
                let regions = [p.display, p.viewArea, p.safeArea].compactMap { $0 }
                guard regions.allSatisfy({ $0.valid }) else { return false }
                if let d = p.display, (d.x != 0 || d.y != 0 || !regions.allSatisfy({ d.contains($0) })) { return false }
                if let v = p.viewArea, let s = p.safeArea, !v.contains(s) { return false }
                return true
            }
            return validPolicy(protocolPolicy) && validPolicy(localPolicy) &&
                (layout == .full ? localPixels == 0 : (1...16383).contains(localPixels))
        }
    }
    struct Store {
        enum Result: Equatable { case absent, invalid, defined(Definition) }
        var defaults: UserDefaults = .standard
        private func key(_ mode: String) -> String? {
            guard !mode.isEmpty, mode.utf8.count <= 128, mode.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
            return "derplay.officialGeometry.v1.\(mode)"
        }
        func read(_ mode: String) -> Result {
            guard let k = key(mode) else { return .invalid }
            guard let raw = defaults.object(forKey: k) else { return .absent }
            guard let data = raw as? Data, data.count <= 16384, let d = try? JSONDecoder().decode(Definition.self, from: data), d.valid else { return .invalid }
            return .defined(d)
        }
        @discardableResult func reset(_ mode: String) -> Bool {
            guard let k = key(mode) else { return false }
            defaults.removeObject(forKey: k)
            return true
        }
        @discardableResult func save(_ d: Definition, mode: String) -> Bool {
            guard let k = key(mode), d.valid, let data = try? JSONEncoder().encode(d) else { return false }
            defaults.set(data, forKey: k); return true
        }
    }
    struct Snapshot: Equatable {
        let mode: String
        let observed: G.Geometry
        let definition: Store.Result
        let rasterWidth: Int
        let rasterHeight: Int
        var protocolCandidate: G.Geometry? {
            guard case let .defined(d) = definition else { return nil }
            return d.protocolPolicy.resolve(observed)
        }
        var localCandidate: G.Composition? {
            guard case let .defined(d) = definition,
                  let geometry = d.localPolicy.resolve(observed), let display = geometry.display?.region else { return nil }
            return G.Composition.plan(display: display, layout: d.layout, localPixels: d.localPixels)
        }
    }
    /// Native pixel size only. Neither a stream raster nor portrait safe insets
    /// constitute evidence of the landscape CarPlay view/safe area.
    static func nativeLandscapeDisplay(width: Double, height: Double) -> G.Geometry {
        guard width.isFinite, height.isFinite, (1...16384).contains(width), (1...16384).contains(height), width.rounded() == width, height.rounded() == height else { return .init() }
        return .init(display: .init(region: .init(x: 0, y: 0, width: Int(max(width,height)), height: Int(min(width,height))), origin: .measured))
    }
}
