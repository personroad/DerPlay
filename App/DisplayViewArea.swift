import Foundation
#if canImport(DerPlayCore)
import DerPlayCore
typealias DisplayViewArea = DerPlayCore.DisplayViewArea
#endif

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
