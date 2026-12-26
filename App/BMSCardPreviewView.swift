import UIKit

/// A schematic background, using the same bitmap and scale as the real video.
/// Example readings stay in this settings view and never enter live telemetry.
final class BMSCardPreviewView: UIView, UIGestureRecognizerDelegate {
    var onMove: ((ANTBMSCardConfiguration.Anchor) -> Void)?
    private var dragging = false
    private var dragOrigin = CGPoint.zero
    private var dragStart: ANTBMSCardConfiguration.Anchor?
    var configuration = ANTBMSCardConfiguration() { didSet { setNeedsDisplay() } }
    var image: CGImage? { didSet { setNeedsDisplay() } }
    var videoAspectRatio: CGFloat = 848 / 480 {
        didSet {
            guard videoAspectRatio != oldValue else { return }
            aspectConstraint?.isActive = false
            aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 1 / max(0.1, videoAspectRatio))
            aspectConstraint?.isActive = true
        }
    }
    private var aspectConstraint: NSLayoutConstraint?
    private var renderedText: [String]?
    private var renderedState: Int?
    private var renderedHasState = false
    private var renderedConfiguration: ANTBMSCardConfiguration?

    func update(reading: ANTBMSReading?, configuration: ANTBMSCardConfiguration, aspectRatio: CGFloat, family: BMSFamily? = nil) {
        if !dragging, self.configuration != configuration { self.configuration = configuration }
        videoAspectRatio = aspectRatio
        var previewReading = reading ?? Self.example
        if reading == nil, let family { previewReading.family = family }
        let text = configuration.lines(for: previewReading)
        if renderedText != text || renderedState != previewReading.stateCode || renderedHasState != previewReading.available.contains("state") || renderedConfiguration?.fields != configuration.fields || renderedConfiguration?.style != configuration.style || renderedConfiguration?.background != configuration.background {
            renderedText = text; renderedConfiguration = configuration
            renderedState = previewReading.stateCode; renderedHasState = previewReading.available.contains("state")
            image = BMSOverlayPresenter.preview(previewReading, configuration: configuration)
        }
        accessibilityValue = (reading == nil ? "示例数据，非实时读数。" : "实时数据。")
            + (self.configuration.customAnchor == nil ? configuration.position.title : "自定义位置") + "，" + text.joined(separator: "，")
    }

    static let example = ANTBMSReading(voltage: 82.78, current: -12.3, power: -1018, stateOfCharge: 78,
        stateOfHealth: nil, stateCode: 4, capacityAh: 170, remainingAh: 131.92, cells: [4.1, 4.106],
        temperatures: [14], mosTemperature: 15, protectionBits: 0, warningBits: 0)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false; isAccessibilityElement = true; accessibilityLabel = "BMS 卡片布局预览"
        layer.cornerRadius = 12; clipsToBounds = true
        aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 480 / 848)
        aspectConstraint?.isActive = true
        accessibilityHint = "拖动卡片调整位置，也可以使用下方位置菜单和微调按钮。"
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.delegate = self; addGestureRecognizer(pan)
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "向左移动") { [weak self] _ in self?.nudge(dx: -0.05, dy: 0) ?? false },
            UIAccessibilityCustomAction(name: "向右移动") { [weak self] _ in self?.nudge(dx: 0.05, dy: 0) ?? false },
            UIAccessibilityCustomAction(name: "向上移动") { [weak self] _ in self?.nudge(dx: 0, dy: -0.05) ?? false },
            UIAccessibilityCustomAction(name: "向下移动") { [weak self] _ in self?.nudge(dx: 0, dy: 0.05) ?? false }
        ]
    }
    private var cardFrame: CGRect {
        guard let image else { return .zero }
        return configuration.overlayFrame(in: bounds, imageSize: CGSize(width: image.width, height: image.height))
    }
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let location = recognizer.location(in: self)
        let frame = cardFrame
        let target = frame.insetBy(dx: -max(12, (44 - frame.width) / 2), dy: -max(12, (44 - frame.height) / 2))
        return location.x > 16 && target.contains(location)
    }
    @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began: dragging = true; dragOrigin = cardFrame.origin; dragStart = configuration.customAnchor
        case .changed, .ended:
            let translation = recognizer.translation(in: self), frame = cardFrame
            let margin = min(max(6, bounds.width * 0.007), min(bounds.width, bounds.height) / 4)
            let x = Double((dragOrigin.x + translation.x - bounds.minX - margin) / max(1, bounds.width - 2 * margin - frame.width))
            let y = Double((dragOrigin.y + translation.y - bounds.minY - margin) / max(1, bounds.height - 2 * margin - frame.height))
            configuration.customAnchor = .init(x: x, y: y)
            if recognizer.state == .ended, let anchor = configuration.customAnchor { dragging = false; onMove?(anchor) }
        case .cancelled, .failed: dragging = false; configuration.customAnchor = dragStart
        default: break
        }
    }
    @discardableResult
    func nudge(dx: Double, dy: Double) -> Bool {
        let old = configuration.anchor
        let anchor = ANTBMSCardConfiguration.Anchor(x: old.x + dx, y: old.y + dy)
        guard anchor != old else { return false }
        configuration.customAnchor = anchor; onMove?(anchor); return true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ rect: CGRect) {
        UIColor.secondarySystemBackground.setFill(); UIRectFill(bounds)
        let roads = UIBezierPath()
        for x in stride(from: CGFloat(24), to: bounds.width, by: 54) {
            roads.move(to: CGPoint(x: x, y: 0)); roads.addLine(to: CGPoint(x: x + 24, y: bounds.height))
        }
        for y in stride(from: CGFloat(22), to: bounds.height, by: 42) {
            roads.move(to: CGPoint(x: 0, y: y)); roads.addLine(to: CGPoint(x: bounds.width, y: y + 12))
        }
        UIColor.separator.withAlphaComponent(0.45).setStroke(); roads.lineWidth = 7; roads.stroke()
        let route = UIBezierPath()
        route.move(to: CGPoint(x: bounds.width * 0.3, y: bounds.height))
        route.addLine(to: CGPoint(x: bounds.width * 0.4, y: bounds.height * 0.52))
        route.addLine(to: CGPoint(x: bounds.width * 0.63, y: bounds.height * 0.52))
        route.addLine(to: CGPoint(x: bounds.width * 0.68, y: 0))
        UIColor.systemBlue.withAlphaComponent(0.7).setStroke(); route.lineWidth = 5; route.lineJoinStyle = .round; route.stroke()
        guard let image else { return }
        UIImage(cgImage: image).draw(in: cardFrame)
        UIColor.systemBlue.withAlphaComponent(0.8).setStroke()
        let outline = UIBezierPath(roundedRect: cardFrame.insetBy(dx: -2, dy: -2), cornerRadius: 5)
        outline.setLineDash([4, 3], count: 2, phase: 0); outline.lineWidth = 1; outline.stroke()
    }
}


/// Settings schematic for the configured single-edge reservation. Uses the same
/// panel layout and position parameters; never publishes video or telemetry.
final class BMSReservedPreviewView: UIView {
    var onMove: ((ANTBMSCardConfiguration.Anchor, DerPlayGeometryAdapter.StartupOperation, ANTBMSCardConfiguration) -> Bool)?
    private var savedConfiguration = ANTBMSCardConfiguration()
    private struct Drag {
        let operation: DerPlayGeometryAdapter.StartupOperation
        let strip: CGRect
        let configuration: ANTBMSCardConfiguration
        let origin: CGPoint
    }
    private var drag: Drag?
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(movePanel(_:)))
    private let panel = BMSOverlaySurface()
    private var operation: DerPlayGeometryAdapter.StartupOperation?
    private var aspectConstraint: NSLayoutConstraint?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12; clipsToBounds = true
        panel.isUserInteractionEnabled = false
        addSubview(panel)
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityLabel = "BMS 本机预留区布局预览"
        accessibilityHint = "自定义大小时拖动显示框，或使用位置微调。"
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "向左移动") { [weak self] _ in self?.nudge(dx: -0.05, dy: 0) ?? false },
            UIAccessibilityCustomAction(name: "向右移动") { [weak self] _ in self?.nudge(dx: 0.05, dy: 0) ?? false },
            UIAccessibilityCustomAction(name: "向上移动") { [weak self] _ in self?.nudge(dx: 0, dy: -0.05) ?? false },
            UIAccessibilityCustomAction(name: "向下移动") { [weak self] _ in self?.nudge(dx: 0, dy: 0.05) ?? false }
        ]
        aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 9 / 16)
        aspectConstraint?.isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func update(operation: DerPlayGeometryAdapter.StartupOperation?, reading: ANTBMSReading?,
                configuration: ANTBMSCardConfiguration, family: BMSFamily) {
        if self.operation != operation || savedConfiguration != configuration { cancelDrag() }
        savedConfiguration = configuration
        if self.operation != operation {
            self.operation = operation
            // Dropping an old output reservation must also drop its old aspect.
            aspectConstraint?.isActive = false
            let ratio = operation.map { CGFloat($0.height) / CGFloat($0.width) } ?? (9.0 / 16.0)
            aspectConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: ratio)
            aspectConstraint?.isActive = true
            setNeedsDisplay(); setNeedsLayout()
        }
        var value = reading ?? BMSCardPreviewView.example
        if reading == nil { value.family = family }
        if drag == nil { panel.configuration = configuration }
        setNeedsLayout()
        accessibilityValue = (reading == nil ? "示例数据。" : "实时数据。") +
            (configuration.reservedCustomAnchor == nil ? configuration.reservedPosition.title : "自定义位置")
        panel.localRows = configuration.localRows(for: value)
        panel.localAlarm = value.hasAlarm
        panel.statusPanel = ANTBMSStatusPanel(reading: value)
    }
    private var fullStrip: CGRect? { operation?.reservedFrame(viewport: bounds, safe: bounds) }
    private var strip: CGRect? {
        guard let operation, let fullStrip else { return nil }
        return savedConfiguration.reservedRegions(in: fullStrip, vertical: operation.verticalStrip)?.battery
    }
    private func cancelDrag() {
        guard drag != nil else { return }
        drag = nil; panel.configuration = savedConfiguration
        pan.isEnabled = false; pan.isEnabled = true
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelDrag() }
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, savedConfiguration.customSize != nil, let strip,
              let frame = savedConfiguration.reservedPanelFrame(in: strip),
              frame.width < strip.width || frame.height < strip.height else { return false }
        return frame.contains(gestureRecognizer.location(in: self))
    }
    @objc private func movePanel(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard let operation, let strip, let frame = savedConfiguration.reservedPanelFrame(in: strip) else { return }
            drag = Drag(operation: operation, strip: strip, configuration: savedConfiguration, origin: frame.origin)
        case .changed, .ended:
            guard let drag, drag.operation == operation, drag.strip == strip,
                  drag.configuration == savedConfiguration else { cancelDrag(); return }
            let delta = recognizer.translation(in: self)
            let origin = CGPoint(x: drag.origin.x + delta.x, y: drag.origin.y + delta.y)
            guard let anchor = drag.configuration.reservedAnchor(in: drag.strip, proposedOrigin: origin) else { cancelDrag(); return }
            var draft = drag.configuration; draft.reservedCustomAnchor = anchor
            panel.configuration = draft
            if recognizer.state == .ended {
                self.drag = nil
                if anchor == savedConfiguration.reservedAnchor || onMove?(anchor, drag.operation, drag.configuration) != true {
                    panel.configuration = savedConfiguration
                }
            }
        case .cancelled, .failed: cancelDrag()
        default: break
        }
    }
    @discardableResult
    func nudge(dx: Double, dy: Double) -> Bool {
        guard drag == nil, let operation, let strip, savedConfiguration.customSize != nil,
              let frame = savedConfiguration.reservedPanelFrame(in: strip) else { return false }
        let old = savedConfiguration.reservedAnchor
        let anchor = ANTBMSCardConfiguration.Anchor(x: old.x + (frame.width < strip.width ? dx : 0),
                                                    y: old.y + (frame.height < strip.height ? dy : 0))
        guard anchor != old else { return false }
        return onMove?(anchor, operation, savedConfiguration) == true
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let drag, drag.strip != strip { cancelDrag() }
        panel.frame = bounds
        panel.reservedVertical = operation?.verticalStrip == true
        panel.reservedFrame = fullStrip
        panel.isHidden = panel.reservedFrame == nil
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let operation else { return }
        let scale = min(bounds.width / CGFloat(operation.width), bounds.height / CGFloat(operation.height))
        let canvas = CGRect(x: bounds.midX - CGFloat(operation.width) * scale / 2,
                            y: bounds.midY - CGFloat(operation.height) * scale / 2,
                            width: CGFloat(operation.width) * scale, height: CGFloat(operation.height) * scale)
        let strip = operation.strip
        let frame = CGRect(x: canvas.minX + CGFloat(strip.x) * scale, y: canvas.minY + CGFloat(strip.y) * scale,
                           width: CGFloat(strip.width) * scale, height: CGFloat(strip.height) * scale)
        UIColor.systemBlue.withAlphaComponent(0.12).setFill(); UIRectFill(canvas)
        UIColor.systemGreen.withAlphaComponent(0.18).setFill(); UIRectFill(frame)
        UIColor.systemGreen.setStroke()
        let outline = UIBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5))
        outline.setLineDash([4, 3], count: 2, phase: 0); outline.stroke()
    }
}
