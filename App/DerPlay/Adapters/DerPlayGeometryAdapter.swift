import Foundation

// R518 editor maps to the one extended CarWithin DisplayViewArea record.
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
    /// R518 startup preset: preserve the explicit local shared-wallpaper intent
    /// in the same output-scoped record; do not infer intent from wire geometry.
    static func startupSettings(definition: S.Definition, width: Int, height: Int,
                                layout: G.Layout, pixels: Int, sharedWallpaper: Bool) -> DisplayViewArea.Settings? {
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard var next = try? CarPlayGeometryEditor.startupPreset(definition, raster: raster,
                       layout: layout, pixels: pixels, sharedWallpaper: sharedWallpaper) else { return nil }
        let shared = next.sharedWallpaper == true
        next.sharedWallpaper = nil
        guard var result = settings(definition: next, width: width, height: height) else { return nil }
        if shared {
            guard var override = result.protocolOverride else { return nil }
            override.sharedWallpaper = true
            guard override.isApplicable(to: result.area, width: width, height: height) else { return nil }
            result.protocolOverride = override
        }
        return result
    }
    /// Only the three wire regions and outside-drawing flag are supported here.
    /// The R518 editor supplies coordinates; CarWithin supplies the wire builder.
    static func settings(definition: S.Definition, width: Int, height: Int) -> DisplayViewArea.Settings? {
        guard definition.valid else { return nil }
        let policy = definition.protocolPolicy
        var viewOnly = definition
        viewOnly.protocolPolicy.safeArea = nil
        viewOnly.protocolPolicy.drawOutsideSafeArea = nil
        guard let area = area(definition: viewOnly, width: width, height: height) else { return nil }
        guard policy.safeArea != nil || policy.drawOutsideSafeArea != nil else { return .init(area: area) }
        let rect = policy.safeArea.map { DisplayViewArea.Rect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        let override = DisplayViewArea.ProtocolOverride(width: width, height: height, safeArea: rect, drawOutside: policy.drawOutsideSafeArea)
        guard override.isApplicable(to: area, width: width, height: height) else { return nil }
        return .init(area: area, protocolOverride: override)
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
        var protocolOverride: DisplayViewArea.ProtocolOverride? = nil
        var localSplit: DisplayViewArea.LocalSplit? = nil
        var instrument: String? = nil

        var raster: G.Rect { .init(x: 0, y: 0, width: width, height: height) }
        var applicableOverride: DisplayViewArea.ProtocolOverride? {
            guard let protocolOverride, protocolOverride.isApplicable(to: saved, width: width, height: height) else { return nil }
            return protocolOverride
        }
        var definition: S.Definition {
            var d = DerPlayGeometryAdapter.definition(area: saved, width: width, height: height)
            if let override = applicableOverride {
                d.protocolPolicy.safeArea = override.safeArea.map { .init(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
                d.protocolPolicy.drawOutsideSafeArea = override.drawOutside
                if override.sharedWallpaper { d.sharedWallpaper = true }
            }
            return d
        }
        func settings(for definition: S.Definition) -> DisplayViewArea.Settings? {
            DerPlayGeometryAdapter.settings(definition: definition, width: width, height: height)
        }
        /// Use R518 visual editing with the same protocol validation and save
        /// path as the coordinate form. No second local layout store.
        enum ProtocolRegion { case view, safe }
        var effectiveView: G.Rect {
            let v = saved.rect(width: width, height: height)
            return .init(x: v.x, y: v.y, width: v.width, height: v.height)
        }
        func editedProtocolRegion(_ field: ProtocolRegion, region: G.Rect?) -> DisplayViewArea.Settings? {
            guard raster.valid, protocolOverride == applicableOverride else { return nil }
            let policy = definition.protocolPolicy
            let old = field == .view ? policy.viewArea : policy.safeArea
            // Saving an unchanged draft must not silently disable shared wallpaper.
            if old == region { return .init(area: saved, protocolOverride: applicableOverride, localSplit: localSplit) }
            let view = field == .view ? region : policy.viewArea
            let safe = field == .safe ? region : policy.safeArea
            guard let next = try? CarPlayGeometryEditor.replaceProtocol(definition,
                display: CarPlayGeometryEditor.text(policy.display), viewArea: CarPlayGeometryEditor.text(view),
                safeArea: CarPlayGeometryEditor.text(safe),
                drawOutside: policy.drawOutsideSafeArea.map { $0 ? "1" : "0" } ?? "") else { return nil }
            return settings(for: next)
        }
        func visualSettings(_ candidate: DisplayViewArea) -> DisplayViewArea.Settings? {
            guard let area = visualArea(candidate), protocolOverride == applicableOverride else { return nil }
            if let override = applicableOverride, !override.isApplicable(to: area, width: width, height: height) { return nil }
            return .init(area: area, protocolOverride: applicableOverride, localSplit: area.isFull && applicableOverride == nil ? localSplit : nil)
        }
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

// R518 startup reservedStrip/reservedFrame, using the existing CarWithin
// declaration rather than a second protocol/session or a pixel-content guess.
extension DerPlayGeometryAdapter {
    struct PreviewPlacement: Equatable {
        let widthMultiplier: CGFloat, heightMultiplier: CGFloat
        let centerXFactor: CGFloat, centerYFactor: CGFloat
        func centerOffset(cardSize: CGSize) -> CGPoint {
            .init(x: cardSize.width * centerXFactor, y: cardSize.height * centerYFactor)
        }
    }
    /// Rectangular source crop for the phone preview only. It does not imply
    /// a reserved strip, a local composition, or a change to the HID raster.
    struct PreviewCrop: Equatable {
        let width: Int, height: Int
        let operation: G.Rect
        func matches(raster: CGSize?, presentation: CGSize?) -> Bool {
            FullscreenSafeAreaGeometry.matchesProtocolRaster(raster, width: width, height: height) &&
            FullscreenSafeAreaGeometry.matchesCanvasAspect(presentation, width: width, height: height, relativeTolerance: 0.000001)
        }
        /// R518 preview crop: the original full raster is enlarged behind the
        /// permanent clipped card. Ratios remain independent of UIKit layout.
        var previewAspect: CGFloat { CGFloat(operation.height) / CGFloat(operation.width) }
        func previewPlacement(rotated: Bool) -> PreviewPlacement {
            let w = CGFloat(width), h = CGFloat(height)
            let cw = CGFloat(operation.width), ch = CGFloat(operation.height)
            let cx = CGFloat(operation.x) + cw / 2, cy = CGFloat(operation.y) + ch / 2
            return .init(widthMultiplier: w / cw, heightMultiplier: h / ch,
                centerXFactor: rotated ? (cy - h / 2) / ch : (w / 2 - cx) / cw,
                centerYFactor: rotated ? (w / 2 - cx) / cw : (h / 2 - cy) / ch)
        }
    }

    /// Match the existing /info declaration precedence without changing the
    /// provider or its wire fields: valid explicit Safe Area, measured local
    /// Safe Area for a full View Area, otherwise the effective View Area.
    /// No output-mode gate; full-raster Safe Area needs no crop.
    static func safeAreaPreview(area: DisplayViewArea, override: DisplayViewArea.ProtocolOverride?,
                                local: DisplayViewArea.Rect?, width: Int, height: Int) -> PreviewCrop? {
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard raster.valid else { return nil }
        var safe = area.rect(width: width, height: height)
        if area.isFull, let local, local.width >= 320, local.height >= 320,
           raster.contains(.init(x: local.x, y: local.y, width: local.width, height: local.height)) {
            safe = local
        }
        if let override, override.isApplicable(to: area, width: width, height: height),
           let explicit = override.safeArea {
            safe = explicit
        }
        let rect = G.Rect(x: safe.x, y: safe.y, width: safe.width, height: safe.height)
        guard raster.contains(rect), rect != raster else { return nil }
        return .init(width: width, height: height, operation: rect)
    }

    struct StartupOperation: Equatable {
        let width: Int, height: Int
        let operation: G.Rect
        let strip: G.Rect
        var verticalStrip: Bool { strip.height == height }
        var previewCrop: PreviewCrop { .init(width: width, height: height, operation: operation) }
        func matches(raster: CGSize?, presentation: CGSize?) -> Bool {
            previewCrop.matches(raster: raster, presentation: presentation)
        }
        func accepts(_ point: CGPoint) -> Bool {
            guard point.x.isFinite, point.y.isFinite, (0...1).contains(point.x), (0...1).contains(point.y) else { return false }
            let x = Int((point.x * CGFloat(width - 1)).rounded())
            let y = Int((point.y * CGFloat(height - 1)).rounded())
            return x >= operation.x && x < operation.x + operation.width && y >= operation.y && y < operation.y + operation.height
        }
        var previewAspect: CGFloat { previewCrop.previewAspect }
        func previewPlacement(rotated: Bool) -> PreviewPlacement { previewCrop.previewPlacement(rotated: rotated) }
        func reservedFrame(viewport: CGRect, safe: CGRect) -> CGRect? {
            DerPlayGeometryAdapter.reservedFrame(strip, width: width, height: height, viewport: viewport, safe: safe)
        }
    }
    static func startupOperation(area: DisplayViewArea, override: DisplayViewArea.ProtocolOverride?,
                                 width: Int, height: Int, localOnly: Bool) -> StartupOperation? {
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard localOnly, raster.valid else { return nil }
        let view = area.rect(width: width, height: height)
        var operation = G.Rect(x: view.x, y: view.y, width: view.width, height: view.height)
        if area.isFull {
            guard let override, override.sharedWallpaper,
                  override.isApplicable(to: area, width: width, height: height), let safe = override.safeArea else { return nil }
            operation = .init(x: safe.x, y: safe.y, width: safe.width, height: safe.height)
        }
        guard let strip = reservedStrip(operation, width: width, height: height) else { return nil }
        return .init(width: width, height: height, operation: operation, strip: strip)
    }
    /// Reserved strip in full-raster coordinates, never a second video viewport.
    /// Only an unambiguous single-edge split is eligible for automatic mounting.
    static func reservedStrip(_ v: G.Rect, width: Int, height: Int) -> G.Rect? {
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard raster.contains(v) else { return nil }
        for layout in [CarPlayDisplayGeometry.Layout.localLeft, .localRight, .localTop, .localBottom] {
            let horizontal = layout == .localLeft || layout == .localRight
            let pixels = horizontal ? width - v.width : height - v.height
            if let plan = CarPlayDisplayGeometry.Composition.plan(display: raster, layout: layout, localPixels: pixels), plan.carPlay == v { return plan.local }
        }
        return nil
    }

    /// Project reserved raster pixels through the existing aspect-fit video viewport.
    static func reservedFrame(_ strip: G.Rect, width: Int, height: Int, viewport: CGRect, safe: CGRect) -> CGRect? {
        let raster = G.Rect(x: 0, y: 0, width: width, height: height)
        guard raster.contains(strip), viewport.width > 0, viewport.height > 0,
              [viewport.minX, viewport.minY, viewport.width, viewport.height, safe.minX, safe.minY, safe.width, safe.height].allSatisfy({ $0.isFinite }) else { return nil }
        let scale = min(viewport.width / CGFloat(width), viewport.height / CGFloat(height))
        let x = viewport.midX - CGFloat(width) * scale / 2
        let y = viewport.midY - CGFloat(height) * scale / 2
        let frame = CGRect(x: x + CGFloat(strip.x) * scale, y: y + CGFloat(strip.y) * scale,
                           width: CGFloat(strip.width) * scale, height: CGFloat(strip.height) * scale).intersection(safe)
        guard !frame.isNull, frame.width >= 44, frame.height >= 44 else { return nil }
        return frame
    }

}

// Direct R518 placement and adaptive split policy; only a measured native
// fullscreen can activate it. The existing wire declaration remains unchanged.
extension DerPlayGeometryAdapter {
    static let localSplitLayouts: [G.Layout] = [.full, .localLeft, .localRight, .localTop, .localBottom]
    static func physicalDisplay(_ nativeSize: CGSize) -> G.Rect? {
        let w = max(nativeSize.width, nativeSize.height), h = min(nativeSize.width, nativeSize.height)
        guard w.isFinite, h.isFinite, (1...16384).contains(w), (1...16384).contains(h),
              w.rounded() == w, h.rounded() == h else { return nil }
        return .init(x: 0, y: 0, width: Int(w), height: Int(h))
    }
    static func explicitLocalPlan(_ regions: DisplayViewArea.LocalRegions, display: G.Rect, usable: G.Rect,
                                  interaction: S.BatterySplitInteraction, minimumPixels: Int) -> S.LayerPlan? {
        guard regions.valid, regions.width == display.width, regions.height == display.height,
              display.contains(usable), minimumPixels > 0, !interaction.includesStatus || regions.status != nil else { return nil }
        func convert(_ r: DisplayViewArea.Rect) -> G.Rect { .init(x: r.x, y: r.y, width: r.width, height: r.height) }
        let main = convert(regions.main), battery = convert(regions.battery)
        let status = interaction.includesStatus ? regions.status.map(convert) : nil
        guard ([main, battery] + [status].compactMap { $0 }).allSatisfy({ usable.contains($0) && $0.width >= minimumPixels && $0.height >= minimumPixels }) else { return nil }
        // Reuse R518's PanePreferences, layer validation and existing HID mapping.
        var panes = S.PanePreferences(items: [
            .init(content: .carPlayMain, source: .phoneMainVideo, renderer: .phone, role: .primary, region: main, layer: .init(z: 0, touch: .receive)),
            .init(content: .batteryBMS, source: .vehicle, renderer: .receiver, role: .instrument, region: battery, layer: .init(z: 1, touch: interaction.touch))
        ])
        if let status { panes.items.append(.init(content: .warning, source: .vehicle, renderer: .receiver, role: .instrument, region: status, layer: .init(z: 2, touch: .passthrough))) }
        return S.LayerPlan.make(display: display, panes: panes)
    }
    static func localPlacement(_ split: DisplayViewArea.LocalSplit, nativeSize: CGSize,
                               bounds: CGRect, scale: CGFloat, safe: CGRect,
                               videoViewport: CGRect, batteryEnabled: Bool, statusEnabled: Bool) -> CarPlayPanePlacement? {
        guard split.valid, batteryEnabled,
              nativeSize.width.isFinite, nativeSize.height.isFinite,
              (1...16384).contains(nativeSize.width), (1...16384).contains(nativeSize.height),
              nativeSize.width.rounded() == nativeSize.width, nativeSize.height.rounded() == nativeSize.height else { return nil }
        let display = G.Rect(x: 0, y: 0, width: Int(max(nativeSize.width, nativeSize.height)), height: Int(min(nativeSize.width, nativeSize.height)))
        guard let projection = CarPlayPaneProjection(display: display, bounds: bounds, scale: scale, pixelTolerance: 2),
              let usable = projection.containedPixels(in: safe),
              let minimumPixels = projection.minimumPixels(forPoints: 44) else { return nil }
        let interaction: S.BatterySplitInteraction = statusEnabled
            ? (split.details ? .detailsWithStatus : .readOnlyWithStatus)
            : (split.details ? .details : .readOnly)
        if let regions = split.regions {
            guard let plan = explicitLocalPlan(regions, display: display, usable: usable,
                interaction: interaction, minimumPixels: minimumPixels) else { return nil }
            return CarPlayPanePlacement.make(plan: plan, projection: projection, videoViewport: videoViewport,
                safe: safe, preset: false, batteryEnabled: batteryEnabled, explicitVehicleStatus: true)
        }
        guard let definition = try? CarPlayGeometryEditor.adaptiveBatterySplit(.init(), layout: localSplitLayouts[split.side], percent: split.percent, interaction: interaction),
              let pixels = definition.effectiveLocalPixels(in: usable),
              let plan = S.batterySplitPlan(display: display, usable: usable, layout: definition.layout,
                                           localPixels: pixels, interaction: interaction, minimumPixels: minimumPixels) else { return nil }
        return CarPlayPanePlacement.make(plan: plan, projection: projection, videoViewport: videoViewport,
                                         safe: safe, preset: true, batteryEnabled: batteryEnabled)
    }
}
