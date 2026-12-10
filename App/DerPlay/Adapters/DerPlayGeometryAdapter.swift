// R518's editor is pure; the sole persisted/live area remains CarWithin DisplayViewArea.
enum DerPlayGeometryAdapter {
    typealias G = CarPlayDisplayGeometry
    typealias S = CarPlayGeometrySession
    static func definition(area: DisplayViewArea, width: Int, height: Int) -> S.Definition {
        var d = S.Definition()
        guard !area.isFull else { return d }
        let rect = area.rect(width: width, height: height)
        d.protocolPolicy = .init(display: .init(x: 0, y: 0, width: width, height: height),
            viewArea: .init(x: rect.x, y: rect.y, width: rect.width, height: rect.height))
        return d
    }
    /// Only the existing upstream view area is representable. Never silently discard unsupported fields.
    static func area(definition: S.Definition, width: Int, height: Int) -> DisplayViewArea? {
        let policy = definition.protocolPolicy
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard raster.valid, definition.valid, definition.sharedWallpaper != true,
              policy.safeArea == nil, policy.drawOutsideSafeArea == nil,
              definition.localPolicy == .init(), definition.layout == .full, definition.localPixels == 0,
              definition.advanced == nil, definition.panes == nil, definition.localBatterySplit == nil,
              definition.localBatteryFractionPercent == nil,
              policy.display == nil || policy.display == raster else { return nil }
        guard let v = policy.viewArea else { return .full }
        guard raster.contains(v), v.width >= min(DisplayViewArea.minimumSide, width),
              v.height >= min(DisplayViewArea.minimumSide, height) else { return nil }
        let area = DisplayViewArea(left: v.x, right: width - v.x - v.width, top: v.y, bottom: height - v.y - v.height)
        let actual = area.rect(width: width, height: height)
        guard actual.x == v.x, actual.y == v.y, actual.width == v.width, actual.height == v.height else { return nil }
        return area
    }
}

extension DerPlayGeometryAdapter {
    /// One editing transaction targets the original output and effective raster.
    /// This is not a second store; the caller reloads the upstream area before saving.
    struct EditSnapshot: Equatable {
        let output: Int
        let width: Int
        let height: Int
        let saved: DisplayViewArea

        var raster: G.Rect { .init(x: 0, y: 0, width: width, height: height) }
        var definition: S.Definition { DerPlayGeometryAdapter.definition(area: saved, width: width, height: height) }
        func accepts(current: Self, editable: Bool) -> Bool { editable && self == current && raster.valid }
        /// Effective margins are derived from the upstream clamp, not a second store.
        var effectiveArea: DisplayViewArea {
            guard raster.valid else { return .full }
            let rect = saved.rect(width: width, height: height)
            return .init(left: rect.x, right: width - rect.x - rect.width,
                         top: rect.y, bottom: height - rect.y - rect.height)
        }
        /// A visual edit must round-trip exactly through the R518 protocol editor
        /// and upstream renderer. Never silently save a clamped/rounded rectangle.
        func visualArea(_ candidate: DisplayViewArea) -> DisplayViewArea? {
            guard raster.valid, [candidate.left, candidate.right, candidate.top, candidate.bottom].allSatisfy({ (0...16384).contains($0) }) else { return nil }
            if candidate.isFull { return .full }
            let rect = G.Rect(x: candidate.left, y: candidate.top,
                              width: width - candidate.left - candidate.right,
                              height: height - candidate.top - candidate.bottom)
            guard raster.contains(rect) else { return nil }
            var next = S.Definition()
            next.protocolPolicy = .init(display: raster, viewArea: rect)
            guard let result = area(for: next), result == candidate else { return nil }
            return result
        }
        func area(for definition: S.Definition) -> DisplayViewArea? {
            DerPlayGeometryAdapter.area(definition: definition, width: width, height: height)
        }
    }
}
