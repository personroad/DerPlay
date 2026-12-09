import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Candidate editor model only. No change to encoder, protocol coordinates or persisted settings.
/// Coordinates are integer output pixels. Region IDs remain stable through edits.
struct DerPlayDisplayLayout: Equatable, Codable {
    struct Canvas: Equatable, Codable { let width: Int; let height: Int }
    struct Region: Equatable, Codable {
        enum Role: String, Codable, Hashable { case carPlay, battery, media, vehicle }
        let id: String
        let role: Role
        let x: Int, y: Int, width: Int, height: Int
    }
    enum ValidationError: Error, Equatable {
        case invalidCanvas, invalidRegion, duplicateID, missingCarPlay, overlappingRegions, unknownRegion, changedRegionRole
    }
    let canvas: Canvas
    let regions: [Region]

    init(canvas: Canvas, regions: [Region]) throws {
        guard (1...16384).contains(canvas.width), (1...16384).contains(canvas.height) else { throw ValidationError.invalidCanvas }
        var ids = Set<String>()
        for r in regions {
            guard !r.id.isEmpty, r.x >= 0, r.y >= 0, r.width > 0, r.height > 0,
                  r.width <= canvas.width, r.height <= canvas.height,
                  r.x <= canvas.width - r.width, r.y <= canvas.height - r.height else { throw ValidationError.invalidRegion }
            guard ids.insert(r.id).inserted else { throw ValidationError.duplicateID }
        }
        guard regions.filter({ $0.role == .carPlay }).count == 1 else { throw ValidationError.missingCarPlay }
        for (i, a) in regions.enumerated() {
            for b in regions.dropFirst(i + 1) {
                if a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height {
                    throw ValidationError.overlappingRegions
                }
            }
        }
        self.canvas = canvas; self.regions = regions
    }

    private enum CodingKeys: String, CodingKey { case canvas, regions }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(canvas: values.decode(Canvas.self, forKey: .canvas), regions: values.decode([Region].self, forKey: .regions))
    }

    /// An edit returns a new validated value or throws; the original stays intact.
    func replacing(_ region: Region) throws -> Self { try replacing([region]) }

    /// Apply a group of edits against the original identities, validating the final
    /// arrangement once. Swapping adjacent panes need not pass through overlap.
    /// No new renderer roles are enabled by this transaction API.
    func replacing(_ edits: [Region]) throws -> Self {
        var replacements: [String: Region] = [:]
        let originals = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) })
        for edit in edits {
            guard replacements[edit.id] == nil else { throw ValidationError.duplicateID }
            guard let original = originals[edit.id] else { throw ValidationError.unknownRegion }
            guard original.role == edit.role else { throw ValidationError.changedRegionRole }
            replacements[edit.id] = edit
        }
        return try Self(canvas: canvas, regions: regions.map { replacements[$0.id] ?? $0 })
    }
    func adding(_ region: Region) throws -> Self { try Self(canvas: canvas, regions: regions + [region]) }
    func removing(id: String) throws -> Self {
        guard regions.contains(where: { $0.id == id }) else { throw ValidationError.unknownRegion }
        return try Self(canvas: canvas, regions: regions.filter { $0.id != id })
    }

    /// Adapter for the existing single-region preview. The legacy area calculation remains authoritative.
    static func legacy(width: Int, height: Int, rect: DisplayViewArea.Rect) -> Self? {
        try? Self(canvas: Canvas(width: width, height: height), regions: [
            Region(id: "carPlay", role: .carPlay, x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        ])
    }
}

/// Maps validated layout regions to local display points. The same mapping is used by
/// the editor and the live renderer; it does not alter transport or touch coordinates.
struct DerPlayRegionFrames {
    let geometry: DerPlayDisplayPreviewGeometry
    let layout: DerPlayDisplayLayout

    init?(layout: DerPlayDisplayLayout, bounds: CGRect) {
        guard let geometry = DerPlayDisplayPreviewGeometry(canvasWidth: layout.canvas.width,
            canvasHeight: layout.canvas.height, bounds: bounds) else { return nil }
        self.geometry = geometry
        self.layout = layout
    }

    func frame(for region: DerPlayDisplayLayout.Region) -> CGRect {
        geometry.regionFrame(x: region.x, y: region.y, width: region.width, height: region.height)
    }

    func frame(for role: DerPlayDisplayLayout.Region.Role) -> CGRect? {
        guard let region = layout.regions.first(where: { $0.role == role }) else { return nil }
        return frame(for: region)
    }

    /// Locate a pane with half-open edges; shared boundaries belong to at most one region.
    func region(at point: CGPoint) -> DerPlayDisplayLayout.Region? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return layout.regions.first { region in
            // Compare the same projected edges on both sides of a seam. CGRect.maxX
            // reconstructed from origin + width can round differently for adjacent panes.
            let left = geometry.projectX(CGFloat(region.x))
            let right = geometry.projectX(CGFloat(region.x) + CGFloat(region.width))
            let top = geometry.projectY(CGFloat(region.y))
            let bottom = geometry.projectY(CGFloat(region.y) + CGFloat(region.height))
            return point.x >= left && point.x < right && point.y >= top && point.y < bottom
        }
    }
}

/// Shared aspect-fit geometry for the existing margin preview and future visual editor.
struct DerPlayDisplayPreviewGeometry {
    let outer: CGRect
    let scale: CGFloat
    init?(canvasWidth: Int, canvasHeight: Int, bounds: CGRect) {
        guard (1...16384).contains(canvasWidth), (1...16384).contains(canvasHeight),
              !bounds.isNull, !bounds.isInfinite, bounds.size.width > 0, bounds.size.height > 0,
              bounds.width.isFinite, bounds.height.isFinite, bounds.midX.isFinite, bounds.midY.isFinite else { return nil }
        let horizontalScale = bounds.width / CGFloat(canvasWidth)
        let verticalScale = bounds.height / CGFloat(canvasHeight)
        let fittedScale = min(horizontalScale, verticalScale)
        let fittedWidth = CGFloat(canvasWidth) * fittedScale
        let fittedHeight = CGFloat(canvasHeight) * fittedScale
        let fittedX = bounds.midX - fittedWidth / 2
        let fittedY = bounds.midY - fittedHeight / 2
        guard fittedScale.isFinite, fittedScale > 0, fittedWidth.isFinite, fittedHeight.isFinite,
              fittedX.isFinite, fittedY.isFinite, (fittedX + fittedWidth).isFinite,
              (fittedY + fittedHeight).isFinite else { return nil }
        scale = fittedScale
        outer = CGRect(x: fittedX, y: fittedY, width: fittedWidth, height: fittedHeight)
    }
    func projectX(_ x: CGFloat) -> CGFloat { outer.minX + x * scale }
    func projectY(_ y: CGFloat) -> CGFloat { outer.minY + y * scale }

    // Preserve the existing legacy single-region preview mapping exactly.
    func frame(x: Int, y: Int, width: Int, height: Int) -> CGRect {
        CGRect(x: projectX(CGFloat(x)), y: projectY(CGFloat(y)),
               width: CGFloat(width) * scale, height: CGFloat(height) * scale)
    }

    func regionFrame(x: Int, y: Int, width: Int, height: Int) -> CGRect {
        let left = projectX(CGFloat(x))
        let top = projectY(CGFloat(y))
        let right = projectX(CGFloat(x) + CGFloat(width))
        let bottom = projectY(CGFloat(y) + CGFloat(height))
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// Validated source/destination frames for the native fullscreen zoom transition.
/// This is presentation geometry only; it is never reused for remote touch/video coordinates.
struct DerPlayFullscreenZoomPlan: Equatable {
    let fromFrame: CGRect
    let toFrame: CGRect
    let duration: TimeInterval

    init?(from: CGRect, to: CGRect, duration: TimeInterval) {
        func valid(_ rect: CGRect) -> Bool {
            !rect.isNull && !rect.isInfinite && rect.origin.x.isFinite && rect.origin.y.isFinite
                && rect.size.width.isFinite && rect.size.height.isFinite
                && rect.size.width > 0 && rect.size.height > 0
                && rect.size.width <= 16384 && rect.size.height <= 16384
                && rect.maxX.isFinite && rect.maxY.isFinite
        }
        guard valid(from), valid(to), duration.isFinite, duration > 0, duration <= 1 else { return nil }
        self.fromFrame = from.standardized
        self.toFrame = to.standardized
        self.duration = duration
    }
}

/// Uniformly expressed affine mapping from a fullscreen video frame to its destination frame.
/// The host center is the transform origin; this keeps the live video pane aligned during zoom.
struct DerPlayFullscreenZoomTransform: Equatable {
    let scaleX: CGFloat
    let scaleY: CGFloat
    let center: CGPoint

    init?(sourceFrame: CGRect, destinationFrame: CGRect, hostBounds: CGRect) {
        guard DerPlayFullscreenZoomPlan(from: sourceFrame, to: destinationFrame, duration: 0.1) != nil,
              DerPlayFullscreenZoomPlan(from: hostBounds, to: hostBounds, duration: 0.1) != nil else { return nil }
        let x = destinationFrame.width / sourceFrame.width
        let y = destinationFrame.height / sourceFrame.height
        let hostCenter = CGPoint(x: hostBounds.midX, y: hostBounds.midY)
        let mapped = CGPoint(x: destinationFrame.midX - (sourceFrame.midX - hostCenter.x) * x,
                             y: destinationFrame.midY - (sourceFrame.midY - hostCenter.y) * y)
        guard x.isFinite, y.isFinite, x > 0, y > 0, mapped.x.isFinite, mapped.y.isFinite else { return nil }
        scaleX = x
        scaleY = y
        center = mapped
    }
}

/// Shell-only persistence adapter. Built-in outputs keep upstream keys; imported
/// presets use their stable ID, not the shared protocol's integer output ID.
struct DerPlayOutputAreaScope: Equatable {
    let output: Int
    let presetID: String?

    private var presetKey: String? {
        presetID.map { "derplay.carPlayViewArea.preset.\($0)" }
    }

    func load(defaults: UserDefaults = .standard) -> DisplayViewArea {
        if let key = presetKey, let values = defaults.array(forKey: key) as? [Int], values.count == 4 {
            return DisplayViewArea(left: values[0], right: values[1], top: values[2], bottom: values[3])
        }
        // Existing shared configuration remains effective until a preset is edited.
        return DisplayViewArea.load(output: output, defaults: defaults)
    }

    func save(_ area: DisplayViewArea, defaults: UserDefaults = .standard) {
        guard let key = presetKey else { area.save(output: output, defaults: defaults); return }
        // Save explicit full-screen too; removing the key would re-inherit old margins.
        defaults.set([area.left, area.right, area.top, area.bottom], forKey: key)
    }
}
