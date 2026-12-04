// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One verified pixel-to-point projection shared by video, BMS, warning and
/// metadata panes. Never infer a display from a merely proportional viewport.
struct CarPlayPaneProjection {
    let display: CarPlayDisplayGeometry.Rect
    let bounds: CGRect
    let pixelError: CGFloat

    init?(display: CarPlayDisplayGeometry.Rect, bounds: CGRect, scale: CGFloat, pixelTolerance: CGFloat) {
        guard display.valid, display.x == 0, display.y == 0,
              bounds.origin == .zero, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0, scale.isFinite, scale > 0,
              pixelTolerance.isFinite, pixelTolerance >= 0, pixelTolerance <= 2 else { return nil }
        let error = max(abs(bounds.width * scale - CGFloat(display.width)),
                        abs(bounds.height * scale - CGFloat(display.height)))
        guard error.isFinite, error <= pixelTolerance else { return nil }
        self.display = display; self.bounds = bounds; self.pixelError = error
    }

    func frame(_ rect: CarPlayDisplayGeometry.Rect) -> CGRect? {
        guard display.contains(rect) else { return nil }
        let sx = bounds.width / CGFloat(display.width), sy = bounds.height / CGFloat(display.height)
        let left = CGFloat(rect.x) * sx, top = CGFloat(rect.y) * sy
        let right = rect.x + rect.width == display.width ? bounds.maxX : CGFloat(rect.x + rect.width) * sx
        let bottom = rect.y + rect.height == display.height ? bounds.maxY : CGFloat(rect.y + rect.height) * sy
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// Read-only overlay candidate: only cards above every other configured pane.
/// Never reposition a video/BMS view or infer a missing display/scale.
struct CarPlayCardMountPlan {
    typealias C = CarPlayContentCoordinator
    struct Placement: Equatable {
        let pane: C.VisiblePane
        let x: Double, y: Double, width: Double, height: Double
    }
    static func make(_ coordinator: C, generation: UUID, width: Double, height: Double, scale: Double) -> [Placement] {
        guard let plan = coordinator.layout(generation: generation),
              let projection = CarPlayPaneProjection(display: plan.display,
                  bounds: CGRect(x: 0, y: 0, width: width, height: height),
                  scale: CGFloat(scale), pixelTolerance: 0.5) else { return [] }
        return make(coordinator, generation: generation, projection: projection)
    }
    static func make(_ coordinator: C, generation: UUID, projection: CarPlayPaneProjection) -> [Placement] {
        guard let plan = coordinator.layout(generation: generation), plan.display == projection.display,
              projection.pixelError <= 0.5 else { return [] }
        func card(_ content: C.Geometry.PaneItem.Content) -> Bool {
            content == .music || content == .phone || content == .navigationGuidance
        }
        // Even an unready or unsupported pane can become visible later. Never invert its z-order.
        let highestOther = plan.backToFront.filter { !card($0.content) }.map { $0.layer.z }.max()
        return coordinator.visiblePanes(generation: generation).compactMap { pane in
            guard card(pane.entry.content), pane.entry.layer.touch == .passthrough,
                  highestOther.map({ pane.entry.layer.z > $0 }) ?? true,
                  let frame = projection.frame(pane.entry.region) else { return nil }
            return Placement(pane: pane, x: Double(frame.minX), y: Double(frame.minY),
                             width: Double(frame.width), height: Double(frame.height))
        }
    }
}

/// Reconcile verified card placements without treating repeated geometry callbacks
/// as new metadata. The mount owns this state for exactly one host/generation.
struct CarPlayCardMountDelta {
    typealias Placement = CarPlayCardMountPlan.Placement
    typealias Content = CarPlayContentCoordinator.Geometry.PaneItem.Content
    let removed: [Content]
    let render: Set<Content>
    static func make(previous: [Placement], next: [Placement]) -> Self {
        let previousByContent = Dictionary(grouping: previous, by: { $0.pane.entry.content })
        let nextContents = Set(next.map { $0.pane.entry.content })
        let removed = previous.map { $0.pane.entry.content }.filter { !nextContents.contains($0) }
        let render = Set(next.compactMap { item -> Content? in
            let content = item.pane.entry.content
            guard let old = previousByContent[content], old.count == 1,
                  old[0].pane.payload == item.pane.payload else { return content }
            return nil
        })
        return .init(removed: removed, render: render)
    }
}

/// A validated local composition transaction. UIKit owns the real viewport;
/// this model never expands the set of supported protocol/layout combinations.
struct CarPlayPanePlacement {
    let main: CGRect
    let battery: CGRect
    let status: CGRect?
    let touchPlan: CarPlayGeometrySession.LayerPlan
    let adaptiveBMS: Bool
    let projection: CarPlayPaneProjection

    static func make(plan: CarPlayGeometrySession.LayerPlan, projection: CarPlayPaneProjection,
                     videoViewport: CGRect, safe: CGRect, preset: Bool,
                     batteryEnabled: Bool) -> Self? {
        func validViewport(_ rect: CGRect) -> Bool {
            [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
             rect.maxX, rect.maxY].allSatisfy { $0.isFinite } &&
                rect.size.width > 0 && rect.size.height > 0 && projection.bounds.contains(rect)
        }
        guard validViewport(videoViewport), validViewport(safe),
              let surfaces = CarPlayGeometrySession.liveCardSurfacePlan(plan, actualDisplay: projection.display),
              let main = projection.frame(surfaces.main), let battery = projection.frame(surfaces.battery),
              videoViewport.contains(main), safe.contains(battery) else { return nil }
        let interactive = plan.backToFront[1].layer.touch == .receive
        guard !preset || batteryEnabled,
              !interactive || (batteryEnabled && safe.contains(main) && battery.width >= 44 && battery.height >= 44) else { return nil }
        var status: CGRect?
        if let warning = plan.backToFront.first(where: { $0.content == .warning }) {
            // Only the explicit BMS preset has a verified source for status.
            guard preset, let frame = projection.frame(warning.region), safe.contains(frame) else { return nil }
            status = frame
        }
        return .init(main: main, battery: battery, status: status, touchPlan: plan,
                     adaptiveBMS: preset || interactive, projection: projection)
    }
}

#if canImport(UIKit) && canImport(ImageIO)
import UIKit

/// Explicitly mounted, noninteractive overlay. Caller owns session, main/BMS layout,
/// host bounds and physical scale, and must refresh on data/layout changes and stop.
/// ReceiverViewController gates the host lifecycle; no automatic data acquisition.
@MainActor
final class CarPlayCardMount {
    private let overlay = UIView()
    private let music = CarPlayMusicCardView(frame: .zero)
    private let phone = CarPlayPhoneCardView(frame: .zero)
    private let navigation = CarPlayNavigationCardView(frame: .zero)
    private var generation: UUID?
    private weak var host: UIView?
    private var mountedPlacements: [CarPlayCardMountPlan.Placement] = []

    func start(generation token: UUID, aboveSurfacesIn host: UIView) {
        if generation == token, self.host === host, overlay.superview === host { return }
        stop()
        generation = token; self.host = host
        overlay.isUserInteractionEnabled = false
        overlay.clipsToBounds = true
        overlay.backgroundColor = .clear
        overlay.isHidden = true
        overlay.frame = host.bounds
        host.addSubview(overlay)
    }
    func refresh(_ coordinator: CarPlayContentCoordinator, generation token: UUID, projection: CarPlayPaneProjection) {
        // A callback from an old session must not erase the current session's views.
        guard generation == token else { return }
        guard let host, overlay.superview === host, coordinator.generation == token,
              host.bounds == projection.bounds, host.bounds.origin == .zero else { clear(); return }
        if overlay.frame != host.bounds { overlay.frame = host.bounds }
        if host.subviews.last !== overlay { host.bringSubviewToFront(overlay) }
        let placements = CarPlayCardMountPlan.make(coordinator, generation: token,
            projection: projection)
        let delta = CarPlayCardMountDelta.make(previous: mountedPlacements, next: placements)
        // Remove obsolete content before mounting its replacement. No stale
        // card can participate in the new order, even for a single layout pass.
        for content in delta.removed {
            switch content {
            case .music: music.clear(); music.removeFromSuperview()
            case .phone: phone.clear(); phone.removeFromSuperview()
            case .navigationGuidance: navigation.clear(); navigation.removeFromSuperview()
            default: break
            }
        }
        var orderedViews: [UIView] = []
        for item in placements {
            let view: UIView
            let needsRender = delta.render.contains(item.pane.entry.content)
            switch item.pane.payload {
            case .music(let state):
                if needsRender || music.superview !== overlay { music.render(state) }; view = music
            case .phone(let state):
                if needsRender || phone.superview !== overlay { phone.render(state) }; view = phone
            case .navigation(let state):
                if needsRender || navigation.superview !== overlay { navigation.render(state) }; view = navigation
            default: continue
            }
            let frame = CGRect(x: item.x, y: item.y, width: item.width, height: item.height)
            if view.frame != frame { view.frame = frame }
            if view.superview !== overlay { overlay.addSubview(view) }
            orderedViews.append(view)
        }
        // Only reorder views when the actual back-to-front order differs.
        for (index, view) in orderedViews.enumerated() where overlay.subviews[index] !== view {
            overlay.insertSubview(view, at: index)
        }
        overlay.isHidden = overlay.subviews.allSatisfy { $0.isHidden }
        mountedPlacements = placements
    }
    private func clear() {
        mountedPlacements = []
        music.clear(); phone.clear(); navigation.clear()
        music.removeFromSuperview(); phone.removeFromSuperview(); navigation.removeFromSuperview()
        overlay.isHidden = true
    }
    func stop() {
        generation = nil; clear(); overlay.removeFromSuperview(); host = nil
    }
}
#endif
