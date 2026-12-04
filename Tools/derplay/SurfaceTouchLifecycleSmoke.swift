// R371: portable callback harness; UIKit/CoreMedia are test doubles only.
// The Python driver inserts the actual H264Surface touch methods and TouchSlots.
import Foundation

// Minimal native coordinate-space test double. No UIKit rendering is simulated.
final class TestWindow {}
class UIView {
    var attachedWindow: TestWindow?
    var window: TestWindow? { superview?.window ?? attachedWindow }
    func convert(_ point: CGPoint, to window: TestWindow) -> CGPoint {
        var result = point
        var current: UIView? = self
        while let view = current {
            result.x += view.frame.minX - view.bounds.minX
            result.y += view.frame.minY - view.bounds.minY
            current = view.superview
        }
        return result
    }
    var bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
    var frame = CGRect(x: 0, y: 0, width: 400, height: 300)
    weak var superview: UIView?
    func layoutSubviews() {}
    func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
final class UITouch: Hashable {
    var point: CGPoint
    init(_ x: CGFloat = 200, _ y: CGFloat = 150) { point = CGPoint(x: x, y: y) }
    weak var coordinateView: UIView?
    func location(in view: UIView) -> CGPoint {
        // The crop tests supply the translated Surface as the point's source.
        // Older fixtures use an uncropped local coordinate.
        if let source = coordinateView, view === source.superview {
            return CGPoint(x: point.x - source.bounds.minX + source.frame.minX,
                           y: point.y - source.bounds.minY + source.frame.minY)
        }
        return point
    }
    static func == (lhs: UITouch, rhs: UITouch) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
struct UIEvent {}
struct Dimensions { let width: Int32; let height: Int32 }
func CMVideoFormatDescriptionGetDimensions(_ format: Dimensions) -> Dimensions { format }
func CMVideoFormatDescriptionGetPresentationDimensions(_ format: Dimensions,
    usePixelAspectRatio: Bool, useCleanAperture: Bool) -> CGSize {
    CGSize(width: CGFloat(format.width), height: CGFloat(format.height))
}

final class SurfaceHarness: UIView {
    var format: Dimensions? = .init(width: 1600, height: 900)
    var suspended = false
    var awaitingKeyframe = false
    var hasEnqueuedFrame = true
    var onTouches: (([TouchPoint]) -> Void)?
    var onLog: ((String) -> Void)?
    // INSERT_PRODUCTION_PRESENTATION_PROPERTY
    // INSERT_PRODUCTION_TOUCH_METHODS
}
// INSERT_PRODUCTION_TOUCH_SLOTS

@main struct SurfaceTouchLifecycleSmoke {
    static func main() {
        typealias S = CarPlayGeometrySession
        typealias P = S.PaneItem
        let display = S.G.Rect(x: 0, y: 0, width: 1200, height: 800)
        let main = P(content: .carPlayMain, source: .phoneMainVideo, renderer: .phone, role: .primary,
                     region: .init(x: 100, y: 50, width: 800, height: 600), layer: .init(z: 0, touch: .receive))
        let battery = P(content: .batteryBMS, source: .vehicle, renderer: .receiver, role: .overlay,
                        region: .init(x: 600, y: 100, width: 400, height: 400), layer: .init(z: 1, touch: .passthrough))
        let plan = S.LayerPlan.make(display: display, panes: .init(items: [main, battery]))!
        var assertions = 0
        func check(_ value: Bool, _ message: String) { precondition(value, message); assertions += 1 }
        for split in [false, true] {
            let surface = SurfaceHarness()
            surface.attachedWindow = TestWindow()
            if split { surface.setLiveTouchPlan(plan) }
            var events: [[TouchPoint]] = []
            var slots = TouchSlots(count: 2)
            _ = slots.update(source: "browser", points: [.init(id: 77, x: 0.25, y: 0.75)])
            var hid: [(slot: Int, x: Double, y: Double, down: Bool)] = []
            surface.onTouches = { points in events.append(points); hid = slots.update(source: "local", points: points) }
            let a = UITouch()
            surface.format = nil
            surface.touchesBegan([a], with: nil)
            check(events.isEmpty, "no format rejects touch")
            surface.format = .init(width: 1600, height: 900)
            surface.hasEnqueuedFrame = false
            surface.touchesBegan([a], with: nil)
            check(events.isEmpty, "parameter sets without submitted frame reject touch")
            surface.hasEnqueuedFrame = true
            surface.suspended = true
            surface.touchesBegan([a], with: nil)
            check(events.isEmpty, "suspended renderer rejects touch")
            surface.suspended = false
            surface.awaitingKeyframe = true
            surface.touchesBegan([a], with: nil)
            check(events.isEmpty, "keyframe wait rejects touch")
            surface.awaitingKeyframe = false
            surface.touchesBegan([a], with: nil)
            check(events.count == 1 && events.last!.count == 1, "first touch captured")
            check(events.last!.first!.x == 0.5 && events.last!.first!.y == 0.5, "center mapping")
            let id = events.last!.first!.id
            surface.touchesBegan([a], with: nil)
            check(events.count == 1, "duplicate begin ignored")
            a.point = CGPoint(x: 300, y: 150)
            surface.touchesMoved([a], with: nil)
            check(events.last!.first!.id == id && events.last!.first!.x == 0.75, "drag preserves ID and mapping")
            // Layout callback has not arrived yet. The final end must still release HID.
            surface.bounds.size.width = 600
            surface.touchesEnded([a], with: nil)
            check(events.last!.isEmpty, "resize before last end emits release")
            check(hid.contains { !$0.down && $0.x == 0.75 && $0.y == 0.5 }, "HID up at last position")
            check(hid.contains { $0.down && $0.x == 0.25 && $0.y == 0.75 }, "browser contact preserved")
            let count = events.count
            surface.touchesMoved([a], with: nil); surface.touchesEnded([a], with: nil); surface.touchesCancelled([a], with: nil)
            check(events.count == count, "stale events do not reassert or release other touches")
            let b = UITouch(), c = UITouch(250, 150)
            surface.touchesBegan([b, c], with: nil)
            check(events.last!.count == 2 && Set(events.last!.map(\.id)).count == 2, "two distinct contacts")
            surface.bounds.origin.x += 1
            surface.layoutSubviews()
            check(events.last!.isEmpty, "bounds origin change releases all")
            let afterLayout = events.count
            surface.releaseAllTouches(); surface.touchesCancelled([b,c], with: nil)
            check(events.count == afterLayout, "release is idempotent")
            surface.touchesBegan([b], with: nil)
            surface.bounds.size.height += 1
            surface.touchesCancelled([b], with: nil)
            check(events.last!.isEmpty, "resize before final cancel emits release")
            surface.touchesBegan([b], with: nil)
            surface.bounds.size.height += 1
            surface.touchesMoved([b], with: nil)
            check(events.last!.isEmpty, "resize before move emits release")
            // Same-size moves, presentation changes and window replacement
            // invalidate capture even before a UIKit layout callback.
            surface.touchesBegan([b], with: nil)
            surface.frame.origin.x += 8
            surface.touchesMoved([b], with: nil)
            check(events.last!.isEmpty, "same-size window position change releases")
            let afterMove = events.count
            surface.touchesMoved([b], with: nil)
            check(events.count == afterMove, "old finger cannot reenter moved surface")
            surface.touchesBegan([b], with: nil)
            surface.format = .init(width: 1920, height: 1080)
            surface.touchesEnded([b], with: nil)
            check(events.last!.isEmpty, "presentation size change before end releases")
            surface.format = .init(width: 1600, height: 900)
            surface.touchesBegan([b], with: nil)
            surface.attachedWindow = TestWindow()
            surface.layoutSubviews()
            check(events.last!.isEmpty, "window identity change releases")
            surface.touchesBegan([b], with: nil)
            surface.attachedWindow = nil
            surface.touchesCancelled([b], with: nil)
            check(events.last!.isEmpty, "window detachment releases")
            let detachedCount = events.count
            surface.touchesBegan([b], with: nil)
            check(events.count == detachedCount, "detached window rejects new touch")
            surface.attachedWindow = TestWindow()
            surface.touchesBegan([b], with: nil)
            check(events.last!.count == 1, "new capture after attachment")
            surface.setLiveTouchPlan(split ? nil : plan)
            check(events.last!.isEmpty, "plan switch releases capture")
            surface.setLiveTouchPlan(split ? plan : nil)
            // Invalid coordinates cannot re-press a finger after the report has released it.
            let invalid = UITouch()
            surface.touchesBegan([invalid], with: nil)
            invalid.point.x = .nan
            surface.touchesMoved([invalid], with: nil)
            check(events.last!.isEmpty, "invalid coordinate releases capture")
            let afterInvalid = events.count
            invalid.point.x = 200
            surface.touchesMoved([invalid], with: nil)
            check(events.count == afterInvalid, "invalidated finger cannot re-press")
            // Retain a finger while wrapping the 8-bit local ID space repeatedly.
            let held = UITouch()
            surface.touchesBegan([held], with: nil)
            let heldID = events.last!.first!.id
            for _ in 0..<520 {
                let t = UITouch()
                surface.touchesBegan([t], with: nil)
                let ids = events.last!.map(\.id)
                check(ids.count == 2 && Set(ids).count == 2 && ids.contains(heldID), "wrap cannot steal held ID")
                surface.touchesEnded([t], with: nil)
                check(events.last!.count == 1 && events.last!.first!.id == heldID, "other finger remains held")
            }
            surface.touchesEnded([held], with: nil)
            check(events.last!.isEmpty, "normal last end releases")
            let many = Set((0..<256).map { _ in UITouch() })
            surface.touchesBegan(many, with: nil)
            let capacity = split ? 32 : 256 // Preserve existing router capacity, not a HID negotiation change.
            check(events.last!.count == capacity && Set(events.last!.map(\.id)).count == capacity, "all admitted IDs unique")
            let beforeOverflow = events.count
            surface.touchesBegan([UITouch()], with: nil)
            check(events.count == beforeOverflow, "exhausted ID space rejects new finger")
            surface.releaseAllTouches()
            check(events.last!.isEmpty, "full ID space releases")
        }
        // A preview is a clipped window onto the original raster, not a new HID canvas.
        let cropped = SurfaceHarness()
        let parent = UIView()
        parent.attachedWindow = TestWindow()
        parent.bounds = CGRect(x: 0, y: 0, width: 200, height: 175)
        cropped.bounds = CGRect(x: 0, y: 0, width: 400, height: 225)
        cropped.frame = CGRect(x: -100, y: -25, width: 400, height: 225)
        var cropEvents: [[TouchPoint]] = []
        cropped.onTouches = { cropEvents.append($0) }
        cropped.setPreviewClip(true)
        let inside = UITouch(120, 45); inside.coordinateView = cropped
        cropped.touchesBegan([inside], with: nil)
        check(cropEvents.isEmpty, "detached crop cannot begin")
        cropped.superview = parent
        let outside = UITouch(99, 45); outside.coordinateView = cropped
        cropped.touchesBegan([outside], with: nil)
        check(cropEvents.isEmpty, "hidden video pixels cannot begin")
        cropped.touchesBegan([inside], with: nil)
        check(cropEvents.count == 1 && cropEvents.last?.count == 1, "visible crop begins")
        check(abs(cropEvents.last!.first!.x - 0.3) < 0.000001 && abs(cropEvents.last!.first!.y - 0.2) < 0.000001, "visible crop maps to original raster")
        inside.point.x = 99
        cropped.touchesMoved([inside], with: nil)
        check(cropEvents.last!.isEmpty, "drag outside crop releases HID")
        let released = cropEvents.count
        inside.point.x = 120
        cropped.touchesMoved([inside], with: nil)
        cropped.touchesEnded([inside], with: nil)
        check(cropEvents.count == released, "reentry does not resurrect cancelled finger")
        let next = UITouch(250, 100); next.coordinateView = cropped
        cropped.touchesBegan([next], with: nil)
        check(cropEvents.last!.count == 1, "new finger after release works")
        cropped.setPreviewClip(false)
        check(cropEvents.last!.isEmpty, "fullscreen switch releases crop capture")
        cropped.touchesBegan([outside], with: nil)
        check(cropEvents.last!.count == 1, "full canvas admits previously hidden video pixel")
        cropped.releaseAllTouches()
        print("R371 surface lifecycle PASS: \(assertions) assertions")
    }
}
