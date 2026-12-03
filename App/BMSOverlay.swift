import CoreImage
import UIKit

/// Renders a telemetry panel once per changed text. Explicitly reserved cards can toggle a local read-only detail view. The
/// compact bitmap remains the output for Ninebot; detail changes are local only.
final class BMSOverlayPresenter: NSObject {
    private final class CardImageView: UIImageView {
        var activate: (() -> Bool)?
        override func accessibilityActivate() -> Bool { activate?() ?? false }
    }
    private let imageView = CardImageView()
    private var interactive = false
    private var expanded = false
    private var detailText: String?
    private var detailAlarm = false
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(toggleDetails))

    @objc private func toggleDetails() {
        guard interactive, !imageView.isHidden else { return }
        expanded.toggle()
        refreshLocalImage()
    }

    func setReservedInteraction(_ enabled: Bool) {
        let next = enabled && independentRegion
        guard next != interactive else { return }
        interactive = next
        expanded = false
        imageView.isUserInteractionEnabled = next
        imageView.accessibilityTraits = next ? .button : .staticText
        imageView.accessibilityHint = next ? "轻点切换实时电池详情" : nil
        refreshLocalImage()
    }

    private func refreshLocalImage() {
        let text = expanded ? detailText : cachedText
        let image: CGImage?
        if expanded, let text, let config = cachedConfiguration {
            image = Self.render(text, alarm: detailAlarm, background: config.background)
        } else { image = cachedImage }
        imageView.image = image.map { UIImage(cgImage: $0) }
        imageView.accessibilityValue = text?.replacingOccurrences(of: "\n", with: "，")
    }
    private var cachedText: String?
    private var cachedImage: CGImage?
    private var cachedConfiguration: ANTBMSCardConfiguration?
    private weak var legacySurface: UIView?
    private var independentRegion = false
    private var constraints: [NSLayoutConstraint] = []
    var onImage: ((CGImage?, ANTBMSCardConfiguration) -> Void)?

    func attach(to surface: UIView) {
        legacySurface = surface
        if tap.view !== imageView { imageView.addGestureRecognizer(tap) }
        imageView.activate = { [weak self] in
            guard let self, self.interactive, !self.imageView.isHidden else { return false }
            self.toggleDetails(); return true
        }
        imageView.isUserInteractionEnabled = false
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "电池实时信息"
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = true
        surface.addSubview(imageView)
        cachedConfiguration = nil // Layout must be rebuilt even if telemetry arrived before attachment.
    }

    /// Move the existing real telemetry image, not a duplicate or sample card.
    func place(in container: UIView, frame: CGRect) {
        if !independentRegion || imageView.superview !== container {
            NSLayoutConstraint.deactivate(constraints); constraints = []
            imageView.translatesAutoresizingMaskIntoConstraints = true
            imageView.autoresizingMask = []
            container.addSubview(imageView)
            independentRegion = true
        }
        imageView.frame = frame
    }

    // Presentation only: keep the telemetry cache and external bitmap callback alive.
    func setPreviewSuppressed(_ suppressed: Bool) {
        imageView.alpha = suppressed ? 0 : 1
        imageView.accessibilityElementsHidden = suppressed
    }

    func restorePlacement() {
        setReservedInteraction(false)
        guard independentRegion, let surface = legacySurface else { return }
        independentRegion = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(imageView)
        if let configuration = cachedConfiguration, let text = cachedText {
            layout(on: surface, configuration: configuration,
                   lineCount: min(2, text.components(separatedBy: "\n").count))
        }
    }

    func update(enabled: Bool, reading: ANTBMSReading?, status: String,
                configuration: ANTBMSCardConfiguration) {
        guard enabled else {
            let wasVisible = !imageView.isHidden
            imageView.isHidden = true
            cachedText = nil; cachedImage = nil; cachedConfiguration = nil
            detailText = nil; expanded = false; imageView.image = nil
            if wasVisible { onImage?(nil, configuration) }
            return
        }
        let text: String
        if let reading {
            text = configuration.lines(for: reading).joined(separator: "\n")
        } else {
            text = "ANT BMS · 无实时数据\n" + (status.contains("过期") || status.contains("断开") || status.contains("重连")
                ? "连接失联，等待恢复" : "等待电池数据")
        }
        let nextDetail = reading.map { value in
            let fields = ANTBMSCardConfiguration.Field.allCases
            return "电池详情 · " + fields.prefix(3).map { $0.text(value) }.joined(separator: "  ") + (value.hasAlarm ? " · 告警" : "")
                + "\n" + fields.dropFirst(3).map { $0.text(value) }.joined(separator: "  ")
        } ?? text
        let detailChanged = nextDetail != detailText || detailAlarm != (reading?.hasAlarm == true)
        detailText = nextDetail; detailAlarm = reading?.hasAlarm == true
        let previousLineCount = cachedText?.components(separatedBy: "\n").count
        let lineCount = min(2, text.components(separatedBy: "\n").count)
        let changed = text != cachedText || cachedConfiguration != configuration || imageView.isHidden
        let needsLayout = previousLineCount != lineCount || cachedConfiguration != configuration
        if text != cachedText || cachedConfiguration?.background != configuration.background {
            cachedImage = Self.render(text, alarm: reading?.hasAlarm == true, background: configuration.background)
            imageView.image = cachedImage.map { UIImage(cgImage: $0) }
            imageView.accessibilityValue = text.replacingOccurrences(of: "\n", with: "，")
        }
        cachedText = text; cachedConfiguration = configuration
        imageView.isHidden = false
        if changed || (expanded && detailChanged) { refreshLocalImage() }
        if !independentRegion, let surface = imageView.superview, needsLayout {
            layout(on: surface, configuration: configuration, lineCount: lineCount)
        }
        if changed { onImage?(cachedImage, configuration) }
    }

    /// Used by settings only. A sample reading must never enter the live overlay.
    static func preview(_ reading: ANTBMSReading, configuration: ANTBMSCardConfiguration) -> CGImage? {
        render(configuration.lines(for: reading).joined(separator: "\n"),
               alarm: reading.hasAlarm, background: configuration.background)
    }

    private func layout(on surface: UIView, configuration: ANTBMSCardConfiguration, lineCount: Int) {
        NSLayoutConstraint.deactivate(constraints)
        constraints = [
            configuration.position.isAtRight
                ? imageView.trailingAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.trailingAnchor, constant: -6)
                : imageView.leadingAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.leadingAnchor, constant: 6),
            imageView.widthAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.widthAnchor, multiplier: CGFloat(configuration.size.widthFraction)),
            imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor,
                multiplier: CGFloat(lineCount == 1 ? 72 : 122) / 640),
            configuration.position.isAtTop
                ? imageView.topAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.topAnchor, constant: 6)
                : imageView.bottomAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.bottomAnchor, constant: -6)
        ]
        NSLayoutConstraint.activate(constraints)
    }

    private static func render(_ text: String, alarm: Bool, background: ANTBMSCardConfiguration.Background) -> CGImage? {
        let lineCount = min(2, text.components(separatedBy: "\n").count)
        let size = CGSize(width: 640, height: lineCount == 1 ? 72 : 122)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.black.withAlphaComponent(background.opacity).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 16).fill()
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let color: UIColor = alarm ? .systemOrange : .white
            for (index, line) in text.components(separatedBy: "\n").prefix(2).enumerated() {
                let baseFont = UIFont.monospacedDigitSystemFont(ofSize: 36, weight: .semibold)
                let width = (line as NSString).size(withAttributes: [.font: baseFont]).width
                let font = UIFont.monospacedDigitSystemFont(ofSize: min(36, max(18, 36 * 604 / max(1, width))), weight: .semibold)
                (line as NSString).draw(in: CGRect(x: 18, y: CGFloat(12 + index * 50), width: 604, height: 48), withAttributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: paragraph
                ])
            }
        }.cgImage
    }
}
