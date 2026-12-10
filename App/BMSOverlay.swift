import UIKit

/// Noninteractive surface follows video bounds, including rotation and fullscreen changes.
private final class BMSOverlaySurface: UIView {
    let imageView = UIImageView()
    private let localLabel = UILabel()
    var localRows: [String] = [] { didSet { if oldValue != localRows { setNeedsLayout() } } }
    var localAlarm = false { didSet { if oldValue != localAlarm { setNeedsLayout() } } }
    var configuration = ANTBMSCardConfiguration() { didSet { setNeedsLayout() } }
    var reservedFrame: CGRect? { didSet { if oldValue != reservedFrame { setNeedsLayout() } } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "电池实时信息"
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        // R518 adaptive reserved panel; external compact bitmap is untouched.
        localLabel.numberOfLines = 0
        localLabel.lineBreakMode = .byTruncatingTail
        localLabel.textAlignment = .center
        localLabel.isUserInteractionEnabled = false
        localLabel.isAccessibilityElement = true
        localLabel.clipsToBounds = true
        localLabel.layer.cornerRadius = 12
        localLabel.isHidden = true
        addSubview(localLabel)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let reservedFrame {
            let target = reservedFrame.intersection(bounds)
            imageView.isHidden = true
            guard !target.isNull, target.width >= 44, target.height >= 44, !localRows.isEmpty else {
                localLabel.isHidden = true; return
            }
            localLabel.frame = target
            localLabel.isHidden = false
            localLabel.backgroundColor = UIColor.black.withAlphaComponent(configuration.background.opacity)
            localLabel.textColor = localAlarm ? .systemOrange : .white
            localLabel.accessibilityLabel = localRows.joined(separator: "，")
            // R518: fit actual metric rows rather than shrinking a wide bitmap.
            // Reserve the header first, including reported alarms.
            let padding = min(10, min(target.width, target.height) / 8)
            let available = target.insetBy(dx: padding, dy: padding)
            let body = Array(localRows.dropFirst())
            for pointSize in stride(from: 22, through: 11, by: -1) {
                let font = UIFont.monospacedDigitSystemFont(ofSize: CGFloat(pointSize), weight: .semibold)
                for columns in 1...max(1, min(3, body.count)) {
                    var lines = [localRows[0]]
                    for start in stride(from: 0, to: body.count, by: columns) {
                        lines.append(body[start..<min(start + columns, body.count)].joined(separator: "   "))
                    }
                    let widest = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
                    guard widest <= available.width, ceil(font.lineHeight) * CGFloat(lines.count) <= available.height else { continue }
                    localLabel.font = font; localLabel.text = lines.joined(separator: "\n"); return
                }
            }
            localLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            // On undersized strips retain the alarm/data header; avoid clipping it
            // in the middle of a vertically centered multiline label.
            localLabel.text = localAlarm ? "BMS 告警" : localRows[0]
        } else {
            localLabel.isHidden = true
            imageView.isHidden = false
            guard let image = imageView.image?.cgImage else { return }
            imageView.frame = configuration.overlayFrame(in: bounds, imageSize: CGSize(width: image.width, height: image.height))
        }
    }
}

/// Keep the shared compact bitmap for normal overlays and external output.
/// The reserved local strip uses R518 adaptive text only.
final class BMSOverlayPresenter {
    private let surface = BMSOverlaySurface()
    private var cachedText: String?
    private var cachedImage: CGImage?
    private var cachedConfiguration: ANTBMSCardConfiguration?
    var onImage: ((CGImage?, ANTBMSCardConfiguration) -> Void)?

    func attach(to view: UIView) {
        surface.removeFromSuperview()
        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.isHidden = true
        view.addSubview(surface)
        NSLayoutConstraint.activate([surface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: view.trailingAnchor), surface.topAnchor.constraint(equalTo: view.topAnchor),
            surface.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        cachedConfiguration = nil
    }
    func setLocalReservedFrame(_ frame: CGRect?) { surface.reservedFrame = frame }
    // Presentation-only suppression: the cached bitmap and external onImage
    // remain active while the home card shows only the CarPlay operation crop.
    func setPreviewCardSuppressed(_ suppressed: Bool) {
        surface.alpha = suppressed ? 0 : 1
        surface.accessibilityElementsHidden = suppressed
    }

    func update(enabled: Bool, reading: ANTBMSReading?, status: String, configuration: ANTBMSCardConfiguration) {
        if !enabled || reading == nil && configuration.lossDisplay == .hidden {
            let wasVisible = !surface.isHidden
            surface.isHidden = true; cachedText = nil; cachedImage = nil; cachedConfiguration = nil
            surface.imageView.image = nil
            surface.localRows = []; surface.localAlarm = false
            if wasVisible { onImage?(nil, configuration) }
            return
        }
        let text = reading.map { configuration.lines(for: $0).joined(separator: "\n") + "|\($0.stateCode)|\($0.available.contains("state"))" }
            ?? (configuration.lossDisplay == .legacy ? BMSCardRenderer.lossLines(status: status).joined(separator: "\n") : "电池 · 无实时数据")
        // R518 localRows, adapted to the existing multi-family field formatter.
        // An absent reading never becomes a sample or an all-clear message.
        surface.localRows = reading.map { value in
            [value.family.shortName + " BMS" + (value.hasAlarm ? " · 告警" : "")] + configuration.fields.map { field in
                field == .cellDelta ? field.text(value) : "\(field.title)  \(field.text(value))"
            }
        } ?? (configuration.lossDisplay == .legacy ? BMSCardRenderer.lossLines(status: status) : ["电池 · 无实时数据"])
        surface.localAlarm = reading?.hasAlarm == true
        let changed = text != cachedText || cachedConfiguration != configuration || surface.isHidden
        if text != cachedText || cachedConfiguration?.fields != configuration.fields || cachedConfiguration?.style != configuration.style || cachedConfiguration?.background != configuration.background || cachedConfiguration?.lossDisplay != configuration.lossDisplay {
            cachedImage = BMSCardRenderer.render(reading, configuration: configuration, status: status)
            surface.imageView.image = cachedImage.map { UIImage(cgImage: $0) }
            surface.imageView.accessibilityValue = reading.map { configuration.lines(for: $0).joined(separator: "，") } ?? "无实时数据"
        }
        cachedText = text; cachedConfiguration = configuration
        surface.configuration = configuration; surface.isHidden = false
        surface.setNeedsLayout()
        if changed { onImage?(cachedImage, configuration) }
    }
    static func preview(_ reading: ANTBMSReading, configuration: ANTBMSCardConfiguration) -> CGImage? {
        BMSCardRenderer.render(reading, configuration: configuration)
    }
}
