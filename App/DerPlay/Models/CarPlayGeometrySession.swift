// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Independent per-mode official geometry preferences. No migration from legacy
/// operation/canvas and no automatic changes to the negotiated stream.
enum CarPlayGeometrySession {
    typealias G = CarPlayDisplayGeometry
    // Configuration candidates only: these are not protocol field names or values.
    // Nil means no user override, never an inferred capability.
    struct AdvancedPreferences: Codable, Equatable {
        enum Appearance: String, Codable { case light, dark }
        enum StatusBar: String, Codable { case driverSide, bottom }
        enum PaneContent: String, Codable { case receiverUI, phoneMetadata, phoneNavigationStream }
        struct PhysicalSize: Codable, Equatable {
            var widthMM: Double
            var heightMM: Double
            var valid: Bool {
                widthMM.isFinite && heightMM.isFinite && widthMM > 0 && heightMM > 0
            }
        }
        var physicalSize: PhysicalSize? = nil
        var statusBar: StatusBar? = nil
        var appearance: Appearance? = nil
        var mapAppearance: Appearance? = nil
        var cornerClipping: Bool? = nil
        var focusTransfer: Bool? = nil
        var dynamicResize: Bool? = nil
        var paneContent: PaneContent? = nil
        var valid: Bool { physicalSize?.valid ?? true }
    }
    /// Receiver-side content intent only. Not an Ultra capability or wire schema.
    struct PaneItem: Codable, Equatable {
        enum Content: String, Codable, CaseIterable {
            case carPlayMain, navigationMap, navigationGuidance, music, phone, batteryBMS, tirePressure, speed, customControls, vehicleInterface, camera, warning
        }
        enum Source: String, Codable { case phoneMainVideo, phoneNavigationVideo, phoneMetadata, vehicle, receiver }
        enum Renderer: String, Codable { case phone, receiver }
        enum Role: String, Codable { case primary, auxiliary, instrument, vehicleInterface, overlay }
        var content: Content
        var source: Source
        var renderer: Renderer
        var role: Role
        // Receiver display pixels, not phone stream or protocol coordinates.
        var region: G.Rect? = nil
        struct Layer: Codable, Equatable {
            enum Touch: String, Codable { case receive, passthrough, block }
            var z: Int
            var touch: Touch
            var valid: Bool { (-1024...1024).contains(z) }
        }
        var layer: Layer? = nil
        var valid: Bool {
            guard (region?.valid ?? true), (layer?.valid ?? true) else { return false }
            switch (content, source, renderer) {
            case (.carPlayMain, .phoneMainVideo, .phone),
                 (.navigationMap, .phoneNavigationVideo, .phone),
                 (.navigationGuidance, .phoneMetadata, .receiver),
                 (.music, .phoneMetadata, .receiver),
                 (.phone, .phoneMetadata, .receiver),
                 (.batteryBMS, .vehicle, .receiver),
                 (.tirePressure, .vehicle, .receiver),
                 (.speed, .vehicle, .receiver),
                 (.camera, .vehicle, .receiver),
                 (.vehicleInterface, .vehicle, .receiver),
                 (.vehicleInterface, .receiver, .receiver),
                 (.customControls, .receiver, .receiver),
                 (.warning, .vehicle, .receiver),
                 (.warning, .receiver, .receiver): return true
            default: return false
            }
        }
    }
    struct PanePreferences: Codable, Equatable {
        // Order is user intent, not a compositor or overlay z-order.
        var items: [PaneItem]
        var valid: Bool {
            items.count <= PaneItem.Content.allCases.count &&
                Set(items.map { $0.content.rawValue }).count == items.count &&
                items.allSatisfy { $0.valid } &&
                Set(items.compactMap { $0.layer?.z }).count == items.compactMap { $0.layer?.z }.count
        }
    }
    /// Explicit opt-in for a locally rendered BMS split. Older definitions decode
    /// with nil; selecting a layout alone never activates a new compositor.
    enum BatterySplitInteraction: String, Codable, Equatable {
        case readOnly, details, readOnlyWithStatus, detailsWithStatus
        var touch: PaneItem.Layer.Touch { self == .details || self == .detailsWithStatus ? .receive : .passthrough }
        var includesStatus: Bool { self == .readOnlyWithStatus || self == .detailsWithStatus }
        var title: String {
            switch self {
            case .readOnly: return "启用 · 只读"
            case .details: return "启用 · 可切换详情"
            case .readOnlyWithStatus: return "三区域 · 电池与告警 · 只读"
            case .detailsWithStatus: return "三区域 · 电池与告警 · 可切换详情"
            }
        }
    }
    struct Definition: Codable, Equatable {
        var protocolPolicy: G.Policy = .init()
        var sharedWallpaper: Bool? = nil
        var localPolicy: G.Policy = .init()
        var layout: G.Layout = .full
        var localPixels: Int = 0
        var advanced: AdvancedPreferences? = nil
        var panes: PanePreferences? = nil
        var localBatterySplit: BatterySplitInteraction? = nil
        // Optional relative split uses the runtime usable physical area, not an
        // encoded raster or a saved portrait/landscape measurement. Nil retains
        // all historical fixed-pixel definitions.
        var localBatteryFractionPercent: Int? = nil
        func effectiveLocalPixels(in usable: G.Rect) -> Int? {
            guard usable.valid else { return nil }
            guard let fraction = localBatteryFractionPercent else { return localPixels }
            guard localBatterySplit != nil, localPixels == 0, layout != .full,
                  [25, 33, 50].contains(fraction) else { return nil }
            let length = layout == .localLeft || layout == .localRight ? usable.width : usable.height
            let pixels = length * fraction / 100
            return pixels > 0 && pixels < length ? pixels : nil
        }
        var valid: Bool {
            func validPolicy(_ p: G.Policy) -> Bool {
                let regions = [p.display, p.viewArea, p.safeArea].compactMap { $0 }
                guard regions.allSatisfy({ $0.valid }) else { return false }
                if let d = p.display, (d.x != 0 || d.y != 0 || !regions.allSatisfy({ d.contains($0) })) { return false }
                if let v = p.viewArea, let s = p.safeArea, !v.contains(s) { return false }
                return true
            }
            guard (advanced?.valid ?? true), (panes?.valid ?? true) else { return false }
            // A preset and manually bound regions cannot compete for ownership.
            if localBatterySplit != nil {
                guard layout != .full, !(panes?.items.contains { $0.region != nil } ?? false) else { return false }
            }
            if let display = localPolicy.display, let panes,
               !panes.items.compactMap({ $0.region }).allSatisfy({ display.contains($0) }) { return false }
            if advanced?.cornerClipping == true && protocolPolicy.drawOutsideSafeArea == true { return false }
            if let fraction = localBatteryFractionPercent {
                guard [25, 33, 50].contains(fraction), localBatterySplit != nil,
                      layout != .full, localPixels == 0 else { return false }
            }
            return validPolicy(protocolPolicy) && validPolicy(localPolicy) &&
                (localBatteryFractionPercent != nil || (layout == .full ? localPixels == 0 : (1...16383).contains(localPixels)))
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
            guard let k = key(mode), d.valid, let data = try? JSONEncoder().encode(d), data.count <= 16384 else { return false }
            defaults.set(data, forKey: k); return true
        }
    }
    /// Candidate only: never installs views or forwards HID. All bound panes must
    /// have explicit layers; no inferred stacking or touch target for legacy data.
    struct LayerPlan: Equatable {
        enum Hit: Equatable { case outside, none, blocked(PaneItem.Content), target(PaneItem.Content, x: Int, y: Int) }
        struct Entry: Equatable {
            let content: PaneItem.Content
            let region: G.Rect
            let layer: PaneItem.Layer
        }
        let display: G.Rect
        let backToFront: [Entry]
        static func make(display: G.Rect, panes: PanePreferences) -> LayerPlan? {
            guard display.valid, display.x == 0, display.y == 0, panes.valid else { return nil }
            var entries: [Entry] = []
            for item in panes.items {
                guard let region = item.region else { continue }
                guard display.contains(region), let layer = item.layer else { return nil }
                entries.append(.init(content: item.content, region: region, layer: layer))
            }
            guard !entries.isEmpty else { return nil }
            return .init(display: display, backToFront: entries.sorted { $0.layer.z < $1.layer.z })
        }
        func hit(x: Int, y: Int) -> Hit {
            func contains(_ r: G.Rect) -> Bool { x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height }
            guard contains(display) else { return .outside }
            for entry in backToFront.reversed() where contains(entry.region) {
                switch entry.layer.touch {
                case .passthrough: continue
                case .block: return .blocked(entry.content)
                case .receive: return .target(entry.content, x: x - entry.region.x, y: y - entry.region.y)
                }
            }
            return .none
        }
    }
    /// Receiver-pixel touch state machine. The caller serializes events and delivers
    /// cancellations before installing new views. No UIKit or HID assumptions.
    struct TouchRouter {
        enum Phase: Equatable { case began, moved, ended, cancelled }
        struct Event: Equatable {
            let id: Int
            let content: PaneItem.Content
            let phase: Phase
            let x: Int
            let y: Int
        }
        private enum Contact {
            case ignored
            case captured(LayerPlan.Entry, x: Int, y: Int)
        }
        private var contacts: [Int: Contact] = [:]
        private(set) var plan: LayerPlan?
        // Receiver-side resource bound, not a negotiated HID contact limit.
        private let capacity = 32
        init(plan: LayerPlan? = nil) { self.plan = plan }
        var activeCount: Int { contacts.count }
        mutating func begin(id: Int, x: Int, y: Int) -> Event? {
            guard contacts[id] == nil, contacts.count < capacity else { return nil }
            guard let plan, case let .target(content, lx, ly) = plan.hit(x: x, y: y),
                  let entry = plan.backToFront.first(where: { $0.content == content }) else {
                contacts[id] = .ignored
                return nil
            }
            contacts[id] = .captured(entry, x: lx, y: ly)
            return .init(id: id, content: content, phase: .began, x: lx, y: ly)
        }
        private func local(_ entry: LayerPlan.Entry, x: Int, y: Int) -> (Int, Int) {
            let r = entry.region
            // Clamp before subtraction: even Int.min/max input is safe.
            return (min(max(x, r.x), r.x + r.width - 1) - r.x,
                    min(max(y, r.y), r.y + r.height - 1) - r.y)
        }
        mutating func move(id: Int, x: Int, y: Int) -> Event? {
            guard case let .captured(entry, _, _)? = contacts[id] else { return nil }
            let (lx, ly) = local(entry, x: x, y: y)
            contacts[id] = .captured(entry, x: lx, y: ly)
            return .init(id: id, content: entry.content, phase: .moved, x: lx, y: ly)
        }
        mutating func end(id: Int, x: Int, y: Int) -> Event? {
            guard case let .captured(entry, _, _)? = contacts.removeValue(forKey: id) else { return nil }
            let (lx, ly) = local(entry, x: x, y: y)
            return .init(id: id, content: entry.content, phase: .ended, x: lx, y: ly)
        }
        mutating func cancel(id: Int) -> Event? {
            guard case let .captured(entry, x, y)? = contacts.removeValue(forKey: id) else { return nil }
            return .init(id: id, content: entry.content, phase: .cancelled, x: x, y: y)
        }
        mutating func cancelAll() -> [Event] {
            let ids = contacts.keys.sorted()
            return ids.compactMap { cancel(id: $0) }
        }
        /// Explicit session/layout boundary, including reinstalling an equal plan.
        /// Caller must deliver returned cancellations to old targets before rendering.
        mutating func replacePlan(_ next: LayerPlan?) -> [Event] {
            let events = cancelAll()
            plan = next
            return events
        }
    }
    /// Maps the actual UIKit surface to its configured receiver-pixel region.
    /// Only the existing main video is eligible for the first live integration.
    struct LiveTouchMapping: Equatable {
        let plan: LayerPlan
        let main: G.Rect
        init?(plan: LayerPlan) {
            // Use the same validated extended plan as the live compositor.
            guard let live = CarPlayGeometrySession.liveCardSurfacePlan(plan, actualDisplay: plan.display) else { return nil }
            self.plan = plan; main = live.main
        }
        /// Maps UIKit coordinates through the same aspect-fit picture rectangle used by
        /// AVSampleBufferDisplayLayer.resizeAspect. The surface bounds may include
        /// letterbox bars; those bars clamp to the nearest picture edge, matching the
        /// ordinary (non-pane) HID path instead of stretching touches across the bars.
        private func aspectFitRect(videoSize: CGSize, in bounds: CGRect) -> CGRect? {
            guard videoSize.width.isFinite, videoSize.height.isFinite,
                  bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
                  videoSize.width > 0, videoSize.height > 0, bounds.width > 0, bounds.height > 0 else { return nil }
            let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
            let width = videoSize.width * scale, height = videoSize.height * scale
            guard scale.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
            return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        }
        func pixel(point: CGPoint, videoSize: CGSize, bounds: CGRect, clamp: Bool) -> (Int, Int)? {
            guard point.x.isFinite, point.y.isFinite, bounds.minX.isFinite, bounds.minY.isFinite,
                  bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                  videoSize.width.isFinite, videoSize.height.isFinite,
                  videoSize.width > 0, videoSize.height > 0 else { return nil }
            if !clamp && !bounds.contains(point) { return nil }
            guard let picture = aspectFitRect(videoSize: videoSize, in: bounds) else { return nil }
            let x = (point.x - picture.minX) / picture.width
            let y = (point.y - picture.minY) / picture.height
            guard x.isFinite, y.isFinite else { return nil }
            let normalizedX = min(max(x, 0), 1)
            let normalizedY = min(max(y, 0), 1)
            return (main.x + min(main.width - 1, Int(normalizedX * CGFloat(main.width))),
                    main.y + min(main.height - 1, Int(normalizedY * CGFloat(main.height))))
        }
    }
    /// First live compositor supports only the existing main stream and ANT card.
    /// Reject partial plans, unsupported inputs and touch interception; retain legacy layout.
    struct LivePanePlan: Equatable {
        let main: G.Rect
        let battery: G.Rect
        static func make(_ plan: LayerPlan, actualDisplay: G.Rect) -> LivePanePlan? {
            guard plan.display == actualDisplay, plan.backToFront.count == 2,
                  let main = plan.backToFront.first, let battery = plan.backToFront.last,
                  main.content == .carPlayMain, main.layer.touch == .receive,
                  battery.content == .batteryBMS, battery.layer.touch == .passthrough,
                  actualDisplay.contains(main.region), actualDisplay.contains(battery.region) else { return nil }
            return .init(main: main.region, battery: battery.region)
        }
    }
    private static func disjoint(_ a: G.Rect, _ b: G.Rect) -> Bool {
        a.x >= b.x + b.width || b.x >= a.x + a.width ||
        a.y >= b.y + b.height || b.y >= a.y + a.height
    }
    /// Preserve legacy passthrough plans. An interactive BMS is allowed only in
    /// a truly separate region: it cannot intercept the main video or OEM exit.
    /// Read-only metadata cards may not obscure an interactive BMS region.
    static func liveCardSurfacePlan(_ plan: LayerPlan, actualDisplay: G.Rect) -> LivePanePlan? {
        guard actualDisplay.valid, actualDisplay.x == 0, actualDisplay.y == 0,
              plan.display == actualDisplay, plan.backToFront.count >= 2,
              Set(plan.backToFront.map { $0.content }).count == plan.backToFront.count,
              plan.backToFront.allSatisfy({ $0.layer.valid && actualDisplay.contains($0.region) }),
              zip(plan.backToFront, plan.backToFront.dropFirst()).allSatisfy({ $0.0.layer.z < $0.1.layer.z }) else { return nil }
        let main = plan.backToFront[0], battery = plan.backToFront[1]
        guard main.content == .carPlayMain, main.layer.touch == .receive,
              battery.content == .batteryBMS else { return nil }
        let interactive = battery.layer.touch == .receive
        guard battery.layer.touch == .passthrough || (interactive && disjoint(main.region, battery.region)) else { return nil }
        let extras = plan.backToFront.dropFirst(2)
        let warning = extras.first { $0.content == .warning }
        if let warning {
            // Status uses the existing vehicle presenter. Metadata mounts above
            // it in UIKit, so require the same z-order and a separate region.
            guard extras.first?.content == .warning, warning.layer.touch == .passthrough,
                  disjoint(main.region, battery.region), disjoint(warning.region, main.region),
                  disjoint(warning.region, battery.region) else { return nil }
        }
        for entry in extras where entry.content != .warning {
            guard [.music, .phone, .navigationGuidance].contains(entry.content),
                  entry.layer.touch == .passthrough, disjoint(entry.region, main.region),
                  !interactive || disjoint(entry.region, battery.region),
                  warning.map({ disjoint(entry.region, $0.region) && disjoint(entry.region, battery.region) }) ?? true else { return nil }
        }
        return .init(main: main.region, battery: battery.region)
    }
    /// Local-only preset. Split the usable physical rectangle, then translate the
    /// resulting two disjoint regions back to the physical display pixel space.
    /// The same LayerPlan is consumed by the renderer and existing touch router.
    /// No protocol fields, raster resize, or metadata sources are synthesized.
    static func batterySplitPlan(display: G.Rect, usable: G.Rect, layout: G.Layout,
                                 localPixels: Int, interaction: BatterySplitInteraction,
                                 minimumPixels: Int) -> LayerPlan? {
        guard display.x == 0, display.y == 0, display.contains(usable),
              minimumPixels > 0, minimumPixels <= 16384,
              let split = G.Composition.plan(display: .init(x: 0, y: 0, width: usable.width, height: usable.height),
                                              layout: layout, localPixels: localPixels),
              let local = split.local else { return nil }
        func physical(_ r: G.Rect) -> G.Rect {
            .init(x: usable.x + r.x, y: usable.y + r.y, width: r.width, height: r.height)
        }
        let main = physical(split.carPlay), strip = physical(local)
        var battery = strip
        var status: G.Rect?
        if interaction.includesStatus {
            // Split the local strip perpendicular to its original division. Use
            // one third for status, subject to the same minimum readable size.
            let vertical = layout == .localLeft || layout == .localRight
            let length = vertical ? strip.height : strip.width
            guard length >= minimumPixels * 2 else { return nil }
            let statusLength = max(minimumPixels, length / 3)
            let batteryLength = length - statusLength
            if vertical {
                battery = .init(x: strip.x, y: strip.y, width: strip.width, height: batteryLength)
                status = .init(x: strip.x, y: strip.y + batteryLength, width: strip.width, height: statusLength)
            } else {
                battery = .init(x: strip.x, y: strip.y, width: batteryLength, height: strip.height)
                status = .init(x: strip.x + batteryLength, y: strip.y, width: statusLength, height: strip.height)
            }
        }
        guard ([main, battery] + [status].compactMap { $0 }).allSatisfy({ $0.width >= minimumPixels && $0.height >= minimumPixels }) else { return nil }
        var panes = PanePreferences(items: [
            .init(content: .carPlayMain, source: .phoneMainVideo, renderer: .phone, role: .primary,
                  region: main, layer: .init(z: 0, touch: .receive)),
            .init(content: .batteryBMS, source: .vehicle, renderer: .receiver, role: .instrument,
                  region: battery, layer: .init(z: 1, touch: interaction.touch))
        ])
        if let status {
            panes.items.append(.init(content: .warning, source: .vehicle, renderer: .receiver, role: .instrument,
                region: status, layer: .init(z: 2, touch: .passthrough)))
        }
        return LayerPlan.make(display: display, panes: panes)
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
        /// Explicit regions only; no clipping, inferred placement or stream activation.
        var paneRegionCandidates: [PaneItem.Content: G.Rect]? {
            guard case let .defined(d) = definition, d.valid,
                  let geometry = d.localPolicy.resolve(observed), let display = geometry.display?.region else { return nil }
            let bound = (d.panes?.items ?? []).compactMap { item in item.region.map { (item.content, $0) } }
            guard bound.allSatisfy({ display.contains($0.1) }),
                  bound.allSatisfy({ $0.0 != .carPlayMain || (geometry.viewArea?.region.contains($0.1) ?? true) }) else { return nil }
            return Dictionary(uniqueKeysWithValues: bound)
        }
        /// Only an explicit vehicle/receiver/instrument warning binding can use
        /// the existing ANT status presenter outside the fixed split preset.
        var explicitVehicleStatusAllowed: Bool {
            guard case let .defined(d) = definition, d.valid, d.localBatterySplit == nil,
                  let items = d.panes?.items,
                  let warning = items.first(where: { $0.content == .warning }),
                  warning.source == .vehicle, warning.renderer == .receiver,
                  warning.role == .instrument, warning.region != nil,
                  warning.layer?.touch == .passthrough else { return false }
            return true
        }
        var layerCandidate: LayerPlan? {
            guard case let .defined(d) = definition, d.valid, let panes = d.panes,
                  let geometry = d.localPolicy.resolve(observed), let display = geometry.display?.region else { return nil }
            guard paneRegionCandidates != nil else { return nil }
            return LayerPlan.make(display: display, panes: panes)
        }
        /// Runtime physical bounds are required even when a user supplied a
        /// canvas. Configured view/safe regions further restrict the usable area.
        func localBatteryLayerPlan(actualDisplay: G.Rect, usable: G.Rect, minimumPixels: Int) -> LayerPlan? {
            guard case let .defined(d) = definition, d.valid, let interaction = d.localBatterySplit,
                  let geometry = d.localPolicy.resolve(observed),
                  geometry.display?.region == actualDisplay, actualDisplay.contains(usable) else { return nil }
            var available = usable
            for limit in [geometry.viewArea?.region, geometry.safeArea?.region].compactMap({ $0 }) {
                let x = max(available.x, limit.x), y = max(available.y, limit.y)
                let right = min(available.x + available.width, limit.x + limit.width)
                let bottom = min(available.y + available.height, limit.y + limit.height)
                guard right > x, bottom > y else { return nil }
                available = .init(x: x, y: y, width: right - x, height: bottom - y)
            }
            guard let pixels = d.effectiveLocalPixels(in: available) else { return nil }
            return CarPlayGeometrySession.batterySplitPlan(display: actualDisplay, usable: available,
                layout: d.layout, localPixels: pixels, interaction: interaction, minimumPixels: minimumPixels)
        }
        var localCandidate: G.Composition? {
            guard case let .defined(d) = definition,
                  let geometry = d.localPolicy.resolve(observed), let display = geometry.display?.region else { return nil }
            guard let pixels = d.effectiveLocalPixels(in: display),
                  let plan = G.Composition.plan(display: display, layout: d.layout, localPixels: pixels),
                  geometry.viewArea?.region.contains(plan.carPlay) ?? true else { return nil }
            return plan
        }
    }
    /// Native pixel size only. Neither a stream raster nor portrait safe insets
    /// constitute evidence of the landscape CarPlay view/safe area.
    static func nativeLandscapeDisplay(width: Double, height: Double) -> G.Geometry {
        guard width.isFinite, height.isFinite, (1...16384).contains(width), (1...16384).contains(height), width.rounded() == width, height.rounded() == height else { return .init() }
        return .init(display: .init(region: .init(x: 0, y: 0, width: Int(max(width,height)), height: Int(min(width,height))), origin: .measured))
    }
}
