import Foundation

/// Part of the output frame where CarPlay draws its interface, given as margins in output pixels.
/// The rest of the frame stays black. Useful when an instrument shows only part of the stream,
/// e.g. a custom dashboard layout that crops the middle of a wider frame.
struct DisplayViewArea: Equatable {
    var left = 0
    var right = 0
    var top = 0
    var bottom = 0

    static let full = DisplayViewArea()
    /// CarPlay needs at least 320 points on each side (see the Tailing output); keep that much.
    static let minimumSide = 320

    var isFull: Bool { self == .full }

    struct Rect: Equatable {
        let x: Int, y: Int, width: Int, height: Int
    }

    /// The drawable area inside a `width`×`height` frame. Margins are clamped so the area keeps
    /// at least `minimumSide` (or the whole frame when it is smaller) and even dimensions.
    func rect(width: Int, height: Int) -> Rect {
        if isFull { return Rect(x: 0, y: 0, width: width, height: height) }
        func fit(_ start: Int, _ end: Int, _ total: Int) -> (Int, Int) {
            let room = max(0, total - min(Self.minimumSide, total))
            let start = min(max(0, start), room) & ~1
            let end = min(max(0, end), room - start)
            return (start, (total - start - end) & ~1)
        }
        let (x, w) = fit(left, right, width)
        let (y, h) = fit(top, bottom, height)
        return Rect(x: x, y: y, width: w, height: h)
    }

    // Persisted output ID for the 800X Hard instrument, whose own bar covers the bottom 30 pixels.
    private static let kove800XHardOutputID = 46
    private static func key(_ output: Int) -> String { "carPlayViewArea.\(output)" }

    // Extend the existing output-scoped record, not a parallel geometry store.
    // Legacy four margins remain readable. Extended records bind pixel overrides
    // to the exact raster on which the user edited them.
    struct ProtocolOverride: Equatable {
        let width: Int, height: Int
        let safeArea: Rect?
        let drawOutside: Bool?
        // R518 explicit local intent. Never infer this from ordinary Safe Area coordinates.
        var sharedWallpaper = false

        func isApplicable(to area: DisplayViewArea, width: Int, height: Int) -> Bool {
            guard self.width == width, self.height == height,
                  (1...16384).contains(width), (1...16384).contains(height),
                  safeArea != nil || drawOutside != nil else { return false }
            guard let safe = safeArea else { return !sharedWallpaper }
            let view = area.rect(width: width, height: height)
            if sharedWallpaper {
                guard area.isFull, drawOutside == true,
                      safe.width >= 320, safe.width <= width, safe.height >= 320, safe.height <= height,
                      ((safe.y == 0 && safe.height == height && safe.width < width && (safe.x == 0 || safe.x == width - safe.width)) ||
                       (safe.x == 0 && safe.width == width && safe.height < height && (safe.y == 0 || safe.y == height - safe.height))) else { return false }
            }
            return safe.width >= 320 && safe.height >= 320 &&
                safe.x >= view.x && safe.y >= view.y && safe.x <= view.x + view.width && safe.y <= view.y + view.height &&
                safe.width <= view.x + view.width - safe.x && safe.height <= view.y + view.height - safe.y
        }
    }
    // R518 independent physical-pixel split. This is an alternate record in the
    // existing output-scoped store, never a protocol margin or a second store.
    /// Explicit R518 physical layout is an alternative to the adaptive preset,
    /// stored under the same output-scoped key. No encoded-raster coordinates.
    struct LocalRegions: Equatable {
        let width: Int, height: Int
        let main: Rect, battery: Rect
        let status: Rect?
        var valid: Bool {
            guard (1...16384).contains(width), (1...16384).contains(height) else { return false }
            let all = [main, battery] + [status].compactMap { $0 }
            guard all.allSatisfy({ $0.x >= 0 && $0.y >= 0 && $0.width > 0 && $0.height > 0 &&
                $0.x <= width && $0.y <= height && $0.width <= width - $0.x && $0.height <= height - $0.y }) else { return false }
            for i in all.indices { for j in all.indices where j > i {
                let a = all[i], b = all[j]
                guard a.x + a.width <= b.x || b.x + b.width <= a.x || a.y + a.height <= b.y || b.y + b.height <= a.y else { return false }
            } }
            return true
        }
    }
    struct LocalSplit: Equatable {
        let side: Int, percent: Int
        let details: Bool
        var regions: LocalRegions? = nil
        var valid: Bool { (1...4).contains(side) && [25, 33, 50].contains(percent) && (regions?.valid ?? true) }
    }
    struct Settings: Equatable {
        let area: DisplayViewArea
        var protocolOverride: ProtocolOverride? = nil
        var localSplit: LocalSplit? = nil

        func save(output: Int, defaults: UserDefaults = .standard) {
            if let split = localSplit {
                guard area.isFull, protocolOverride == nil, split.valid else { return }
                var record = [0, 0, 0, 0, split.regions == nil ? -1 : -2, split.side, split.percent, split.details ? 1 : 0]
                if let regions = split.regions {
                    func encode(_ rect: Rect?) -> [Int] { rect.map { [$0.x, $0.y, $0.width, $0.height] } ?? [0, 0, 0, 0] }
                    record += [regions.width, regions.height] + encode(regions.main) + encode(regions.battery) + encode(regions.status)
                }
                defaults.set(record, forKey: DisplayViewArea.key(output))
                return
            }
            guard let override = protocolOverride else { area.save(output: output, defaults: defaults); return }
            guard override.isApplicable(to: area, width: override.width, height: override.height) else { return }
            let rect = override.safeArea
            var record = [area.left, area.right, area.top, area.bottom, override.width, override.height,
                          rect?.x ?? 0, rect?.y ?? 0, rect?.width ?? 0, rect?.height ?? 0,
                          override.drawOutside.map { $0 ? 1 : 0 } ?? -1]
            if override.sharedWallpaper { record.append(1) }
            defaults.set(record, forKey: DisplayViewArea.key(output))
        }
    }

    static func loadSettings(output: Int, defaults: UserDefaults = .standard) -> Settings {
        let fallback = output == kove800XHardOutputID ? DisplayViewArea(bottom: 30) : .full
        guard let record = defaults.array(forKey: key(output)),
              [4, 8, 11, 12, 22].contains(record.count),
              let margins = Array(record.prefix(4)) as? [Int],
              margins.allSatisfy({ (0...16384).contains($0) }) else { return .init(area: fallback) }
        let area = DisplayViewArea(left: margins[0], right: margins[1], top: margins[2], bottom: margins[3])
        if record.count == 8 || record.count == 22 {
            guard area.isFull, let values = record as? [Int], values[4] == (record.count == 8 ? -1 : -2),
                  (0...1).contains(values[7]) else { return .init(area: fallback) }
            var split = LocalSplit(side: values[5], percent: values[6], details: values[7] == 1)
            if record.count == 22 {
                func rect(_ i: Int) -> Rect { .init(x: values[i], y: values[i+1], width: values[i+2], height: values[i+3]) }
                let status = values[18...21].allSatisfy { $0 == 0 } ? nil : rect(18)
                split.regions = .init(width: values[8], height: values[9], main: rect(10), battery: rect(14), status: status)
            }
            return .init(area: .full, localSplit: split.valid ? split : nil)
        }
        guard record.count >= 11, let values = record as? [Int], (-1...1).contains(values[10]),
              record.count == 11 || values[11] == 1 else { return .init(area: area) }
        let safe: Rect? = values[6...9].allSatisfy { $0 == 0 } ? nil : .init(x: values[6], y: values[7], width: values[8], height: values[9])
        let override = ProtocolOverride(width: values[4], height: values[5], safeArea: safe,
                                        drawOutside: values[10] == -1 ? nil : values[10] == 1, sharedWallpaper: record.count == 12)
        return .init(area: area, protocolOverride: override.isApplicable(to: area, width: override.width, height: override.height) ? override : nil)
    }

    static func load(output: Int, defaults: UserDefaults = .standard) -> DisplayViewArea {
        loadSettings(output: output, defaults: defaults).area
    }

    func save(output: Int, defaults: UserDefaults = .standard) {
        if isFull && output != Self.kove800XHardOutputID {
            defaults.removeObject(forKey: Self.key(output))
        } else {
            defaults.set([left, right, top, bottom], forKey: Self.key(output))
        }
    }

}

#if canImport(UIKit)
import UIKit

/// Pixel margin with a value label and a stepper, sized for a settings row accessory.
final class MarginStepper: UIControl {
    private let stepper = UIStepper()
    private let label = UILabel()

    var value: Int {
        get { Int(stepper.value) }
        set { stepper.value = Double(newValue); label.text = "\(Int(stepper.value)) px" }
    }

    init(maximum: Int, step: Int = 8) {
        super.init(frame: .zero)
        stepper.minimumValue = 0
        stepper.maximumValue = Double(max(0, maximum))
        stepper.stepValue = Double(step)
        stepper.autorepeat = true
        label.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        label.textColor = .secondaryLabel
        label.textAlignment = .right
        let stack = UIStackView(arrangedSubviews: [label, stepper])
        stack.spacing = 10
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            label.widthAnchor.constraint(equalToConstant: 72),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        stepper.addAction(UIAction { [unowned self] _ in
            label.text = "\(value) px"
            sendActions(for: .valueChanged)
        }, for: .valueChanged)
        value = 0
        // As a table accessory view the frame is not managed by Auto Layout.
        frame.size = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isEnabled: Bool { didSet { stepper.isEnabled = isEnabled } }
}

/// Output frame (black) with the CarPlay area (green), drawn to scale.
final class ViewAreaPreview: UIView {
    private var frameSize = (width: 16, height: 9)
    private var area = DisplayViewArea.Rect(x: 0, y: 0, width: 16, height: 9)
    private var safeArea: DisplayViewArea.Rect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        heightAnchor.constraint(equalToConstant: 150).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(width: Int, height: Int, area: DisplayViewArea.Rect, safeArea: DisplayViewArea.Rect? = nil) {
        frameSize = (max(1, width), max(1, height))
        self.area = area
        self.safeArea = safeArea
        accessibilityLabel = CWL("CarPlay 区域 {1}×{2}，输出画面 {3}×{4}",
                                 [String(area.width), String(area.height), String(width), String(height)])
        if let safeArea { accessibilityLabel = (accessibilityLabel ?? "") + "; Safe Area \(safeArea.x),\(safeArea.y) \(safeArea.width)×\(safeArea.height)" }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let bounds = self.bounds.insetBy(dx: 16, dy: 10)
        let scale = min(bounds.width / CGFloat(frameSize.width), bounds.height / CGFloat(frameSize.height))
        let outer = CGRect(x: bounds.midX - CGFloat(frameSize.width) * scale / 2,
                           y: bounds.midY - CGFloat(frameSize.height) * scale / 2,
                           width: CGFloat(frameSize.width) * scale, height: CGFloat(frameSize.height) * scale)
        UIColor.black.setFill()
        UIBezierPath(roundedRect: outer, cornerRadius: 4).fill()
        let inner = CGRect(x: outer.minX + CGFloat(area.x) * scale, y: outer.minY + CGFloat(area.y) * scale,
                           width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
        UIColor.systemGreen.withAlphaComponent(0.35).setFill()
        let path = UIBezierPath(rect: inner)
        path.fill()
        UIColor.systemGreen.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        if let safeArea {
            UIColor.systemBlue.setStroke()
            let safe = UIBezierPath(rect: CGRect(x: outer.minX + CGFloat(safeArea.x) * scale,
                y: outer.minY + CGFloat(safeArea.y) * scale, width: CGFloat(safeArea.width) * scale,
                height: CGFloat(safeArea.height) * scale))
            safe.lineWidth = 2; safe.stroke()
        }
        UIColor.separator.setStroke()
        let border = UIBezierPath(roundedRect: outer, cornerRadius: 4)
        border.lineWidth = 1
        border.stroke()
    }
}
#endif
