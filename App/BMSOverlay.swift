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
    private let localLabel = UILabel()
    private let statusLabel: UILabel = {
        let label = UILabel()
        label.isUserInteractionEnabled = false
        label.isAccessibilityElement = true
        label.accessibilityTraits = .staticText
        label.numberOfLines = 0
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.clipsToBounds = true
        label.layer.cornerRadius = 12
        return label
    }()
    private var statusPanel = ANTBMSStatusPanel(reading: nil)
    private var statusEnabled = false
    private struct StatusAppearance: Equatable {
        let enabled: Bool
        let panel: ANTBMSStatusPanel
        let opacity: Double
        let fontSize: CGFloat
    }
    private var statusAppearance: StatusAppearance?

    /// Separate noninteractive local region, never part of the external bitmap.
    func placeStatus(in container: UIView, frame: CGRect?) {
        guard let frame, !frame.isEmpty else { statusLabel.removeFromSuperview(); return }
        if statusLabel.superview !== container { container.addSubview(statusLabel) }
        if statusLabel.frame != frame { statusLabel.frame = frame }
        refreshStatusPanel()
    }

    private func refreshStatusPanel() {
        guard statusLabel.superview != nil else { return }
        let appearance = StatusAppearance(enabled: statusEnabled, panel: statusPanel,
            opacity: cachedConfiguration?.background.opacity ?? 0,
            fontSize: min(20, max(11, statusLabel.bounds.height / 5)))
        guard statusAppearance != appearance else { return }
        statusAppearance = appearance
        statusLabel.isHidden = !appearance.enabled
        statusLabel.backgroundColor = UIColor.black.withAlphaComponent(appearance.opacity)
        statusLabel.textColor = appearance.panel.state == .reportedAlarm ? .systemOrange : .white
        statusLabel.font = .monospacedDigitSystemFont(ofSize: appearance.fontSize, weight: .semibold)
        statusLabel.text = appearance.panel.lines.joined(separator: "\n")
        statusLabel.accessibilityLabel = appearance.panel.lines.joined(separator: "，")
    }
    private var localRows: [String] = []
    private var localDetailRows: [String] = []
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
        if independentRegion && adaptivePanel {
            refreshIndependentPanel()
            return
        }
        localLabel.isHidden = true
        imageView.backgroundColor = .clear
        imageView.layer.cornerRadius = 0
        let text = expanded ? detailText : cachedText
        let image: CGImage?
        if expanded, let text, let config = cachedConfiguration {
            image = Self.render(text, alarm: detailAlarm, background: config.background)
        } else { image = cachedImage }
        imageView.image = image.map { UIImage(cgImage: $0) }
        imageView.accessibilityValue = text?.replacingOccurrences(of: "\n", with: "，")
    }
    /// Fit the real local metrics to the assigned viewport instead of scaling
    /// the wide instrument bitmap to an unreadable strip. This never changes
    /// the compact bitmap sent to the external output.
    private func refreshIndependentPanel() {
        imageView.image = nil
        let rows = expanded ? localDetailRows : localRows
        imageView.accessibilityValue = rows.joined(separator: "，")
        guard let configuration = cachedConfiguration, !rows.isEmpty else {
            localLabel.text = nil; localLabel.isHidden = true
            imageView.backgroundColor = .clear
            return
        }
        imageView.backgroundColor = UIColor.black.withAlphaComponent(configuration.background.opacity)
        imageView.layer.cornerRadius = 12
        let bounds = imageView.bounds
        let padding = min(10, min(bounds.width, bounds.height) / 8)
        let available = bounds.insetBy(dx: padding, dy: padding)
        guard available.width > 0, available.height > 0 else { localLabel.isHidden = true; return }
        localLabel.frame = available
        localLabel.isHidden = false
        localLabel.textColor = detailAlarm ? .systemOrange : .white
        let body = Array(rows.dropFirst())
        // Prefer the largest readable type, then fewer columns. Header stays
        // first so an alarm remains visible even if an undersized pane truncates.
        for pointSize in stride(from: 22, through: 11, by: -1) {
            let font = UIFont.monospacedDigitSystemFont(ofSize: CGFloat(pointSize), weight: .semibold)
            for columns in 1...max(1, min(3, body.count)) {
                var lines = [rows[0]]
                for start in stride(from: 0, to: body.count, by: columns) {
                    lines.append(body[start..<min(start + columns, body.count)].joined(separator: "   "))
                }
                let widest = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
                guard widest <= available.width,
                      ceil(font.lineHeight) * CGFloat(lines.count) <= available.height else { continue }
                localLabel.font = font
                localLabel.text = lines.joined(separator: "\n")
                return
            }
        }
        localLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        localLabel.text = rows.joined(separator: "\n")
    }
    private var cachedText: String?
    private var cachedImage: CGImage?
    private var cachedConfiguration: ANTBMSCardConfiguration?
    private weak var legacySurface: UIView?
    private var independentRegion = false
    private var adaptivePanel = false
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
        imageView.clipsToBounds = true
        localLabel.numberOfLines = 0
        localLabel.lineBreakMode = .byTruncatingTail
        localLabel.textAlignment = .center
        localLabel.isUserInteractionEnabled = false
        localLabel.isAccessibilityElement = false
        localLabel.isHidden = true
        if localLabel.superview !== imageView { imageView.addSubview(localLabel) }
        imageView.accessibilityLabel = "电池实时信息"
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = true
        surface.addSubview(imageView)
        cachedConfiguration = nil // Layout must be rebuilt even if telemetry arrived before attachment.
    }

    /// Move the existing real telemetry image, not a duplicate or sample card.
    func place(in container: UIView, frame: CGRect, adaptive: Bool = false) {
        let moved = !independentRegion || imageView.superview !== container || imageView.frame != frame || adaptivePanel != adaptive
        if moved {
            // A gesture/details state belongs to its old physical region.
            setReservedInteraction(false)
        }
        if !independentRegion || imageView.superview !== container {
            NSLayoutConstraint.deactivate(constraints); constraints = []
            imageView.translatesAutoresizingMaskIntoConstraints = true
            imageView.autoresizingMask = []
            container.addSubview(imageView)
            independentRegion = true
        }
        adaptivePanel = adaptive
        if imageView.frame != frame { imageView.frame = frame }
        if moved { refreshLocalImage() }
    }

    // Presentation only: keep the telemetry cache and external bitmap callback alive.
    func setPreviewSuppressed(_ suppressed: Bool) {
        imageView.alpha = suppressed ? 0 : 1
        imageView.accessibilityElementsHidden = suppressed
    }

    func restorePlacement() {
        statusLabel.removeFromSuperview()
        setReservedInteraction(false)
        guard independentRegion, let surface = legacySurface else { return }
        independentRegion = false
        adaptivePanel = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(imageView)
        refreshLocalImage()
        if let configuration = cachedConfiguration, let text = cachedText {
            layout(on: surface, configuration: configuration,
                   lineCount: min(2, text.components(separatedBy: "\n").count))
        }
    }

    func update(enabled: Bool, reading: ANTBMSReading?, status: String,
                configuration: ANTBMSCardConfiguration) {
        statusEnabled = enabled
        statusPanel = ANTBMSStatusPanel(reading: enabled ? reading : nil)
        defer { refreshStatusPanel() }
        guard enabled else {
            let wasVisible = !imageView.isHidden
            imageView.isHidden = true
            cachedText = nil; cachedImage = nil; cachedConfiguration = nil
            detailText = nil; expanded = false; imageView.image = nil
            localRows = []; localDetailRows = []
            localLabel.text = nil; localLabel.isHidden = true
            imageView.accessibilityValue = nil
            imageView.backgroundColor = .clear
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
        let nextLocalRows = reading.map { configuration.localRows(for: $0, details: false) } ?? text.components(separatedBy: "\n")
        let nextLocalDetailRows = reading.map { configuration.localRows(for: $0, details: true) } ?? nextLocalRows
        let localChanged = localRows != nextLocalRows || localDetailRows != nextLocalDetailRows
        localRows = nextLocalRows; localDetailRows = nextLocalDetailRows
        let alarmChanged = detailAlarm != (reading?.hasAlarm == true)
        let detailChanged = nextDetail != detailText || alarmChanged
        detailText = nextDetail; detailAlarm = reading?.hasAlarm == true
        let previousLineCount = cachedText?.components(separatedBy: "\n").count
        let lineCount = min(2, text.components(separatedBy: "\n").count)
        let changed = text != cachedText || cachedConfiguration != configuration || imageView.isHidden || alarmChanged
        let needsLayout = previousLineCount != lineCount || cachedConfiguration != configuration
        if text != cachedText || cachedConfiguration?.background != configuration.background || alarmChanged {
            cachedImage = Self.render(text, alarm: reading?.hasAlarm == true, background: configuration.background)
            imageView.image = cachedImage.map { UIImage(cgImage: $0) }
            imageView.accessibilityValue = text.replacingOccurrences(of: "\n", with: "，")
        }
        cachedText = text; cachedConfiguration = configuration
        imageView.isHidden = false
        if changed || (expanded && detailChanged) || (independentRegion && adaptivePanel && localChanged) { refreshLocalImage() }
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
