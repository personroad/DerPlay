// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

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
              width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale > 0,
              abs(width * scale - Double(plan.display.width)) <= 0.5,
              abs(height * scale - Double(plan.display.height)) <= 0.5 else { return [] }
        func card(_ content: C.Geometry.PaneItem.Content) -> Bool {
            content == .music || content == .phone || content == .navigationGuidance
        }
        // Even an unready or unsupported pane can become visible later. Never invert its z-order.
        let highestOther = plan.backToFront.filter { !card($0.content) }.map { $0.layer.z }.max()
        return coordinator.visiblePanes(generation: generation).compactMap { pane in
            guard card(pane.entry.content), pane.entry.layer.touch == .passthrough,
                  highestOther.map({ pane.entry.layer.z > $0 }) ?? true else { return nil }
            let r = pane.entry.region
            return Placement(pane: pane, x: Double(r.x)/scale, y: Double(r.y)/scale,
                             width: Double(r.width)/scale, height: Double(r.height)/scale)
        }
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

    func start(generation token: UUID, aboveSurfacesIn host: UIView) {
        stop()
        generation = token; self.host = host
        overlay.isUserInteractionEnabled = false
        overlay.clipsToBounds = true
        overlay.backgroundColor = .clear
        overlay.isHidden = true
        overlay.frame = host.bounds
        host.addSubview(overlay)
    }
    func refresh(_ coordinator: CarPlayContentCoordinator, generation token: UUID, nativeScale: CGFloat) {
        // A callback from an old session must not erase the current session's views.
        guard generation == token else { return }
        guard let host, overlay.superview === host, coordinator.generation == token,
              host.bounds.origin == .zero else { clear(); return }
        overlay.frame = host.bounds
        host.bringSubviewToFront(overlay)
        let placements = CarPlayCardMountPlan.make(coordinator, generation: token,
            width: Double(host.bounds.width), height: Double(host.bounds.height), scale: Double(nativeScale))
        var visible = Set<CarPlayContentCoordinator.Geometry.PaneItem.Content>()
        for item in placements {
            let view: UIView
            switch item.pane.payload {
            case .music(let state): music.render(state); view = music
            case .phone(let state): phone.render(state); view = phone
            case .navigation(let state): navigation.render(state); view = navigation
            default: continue
            }
            visible.insert(item.pane.entry.content)
            view.frame = CGRect(x: CGFloat(item.x), y: CGFloat(item.y), width: CGFloat(item.width), height: CGFloat(item.height))
            if view.superview !== overlay { overlay.addSubview(view) }
            overlay.bringSubviewToFront(view)
        }
        if !visible.contains(.music) { music.clear(); music.removeFromSuperview() }
        if !visible.contains(.phone) { phone.clear(); phone.removeFromSuperview() }
        if !visible.contains(.navigationGuidance) { navigation.clear(); navigation.removeFromSuperview() }
        overlay.isHidden = overlay.subviews.allSatisfy { $0.isHidden }
    }
    private func clear() {
        music.clear(); phone.clear(); navigation.clear()
        music.removeFromSuperview(); phone.removeFromSuperview(); navigation.removeFromSuperview()
        overlay.isHidden = true
    }
    func stop() {
        generation = nil; clear(); overlay.removeFromSuperview(); host = nil
    }
}
#endif
