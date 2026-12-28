import UIKit

/// One surface, reused by the live overlay and the settings-only reserved preview.
final class BMSOverlaySurface: UIView {
    private final class DetailLabel: UILabel {
        var activate: (() -> Bool)?
        override func accessibilityActivate() -> Bool { activate?() ?? false }
    }
    let imageView = UIImageView()
    private let localLabel = DetailLabel()
    private let statusLabel = UILabel()
    var statusPanel = ANTBMSStatusPanel(reading: nil) { didSet { if oldValue != statusPanel { setNeedsLayout() } } }
    var reservedVertical = false { didSet { if oldValue != reservedVertical { collapseDetails(); setNeedsLayout() } } }
    private var physicalBattery: CGRect?
    private var physicalStatus: CGRect?
    func setPhysicalRegions(battery: CGRect?, status: CGRect?) {
        guard physicalBattery != battery || physicalStatus != status else { return }
        physicalBattery = battery; physicalStatus = status
        collapseDetails(); setNeedsLayout()
    }
    private var regions: (battery: CGRect, status: CGRect?)? {
        if let battery = physicalBattery {
            guard bounds.contains(battery), physicalStatus.map({ bounds.contains($0) }) ?? true else { return nil }
            return (battery, physicalStatus)
        }
        guard let r = reservedFrame.flatMap({ configuration.reservedRegions(in: $0.intersection(bounds), vertical: reservedVertical) }) else { return nil }
        return (r.battery, r.status)
    }
    private var panelTarget: CGRect? { regions.flatMap { configuration.reservedPanelFrame(in: $0.battery) } }
    private var expanded = false
    private lazy var detailTap = UITapGestureRecognizer(target: self, action: #selector(detailTapped(_:)))
    var detailRows: [String] = [] { didSet {
        if detailRows.isEmpty && !oldValue.isEmpty { collapseDetails() }
        if oldValue != detailRows { setNeedsLayout() }
    } }
    var permitsDetails: (() -> Bool)?
    private var detailEligible: Bool {
        reservedFrame != nil && !detailRows.isEmpty && !isHidden && isUserInteractionEnabled && window != nil && alpha > 0.99 && permitsDetails?() == true
    }
    func collapseDetails() {
        // Cancel an in-flight gesture when its original region or session is invalidated.
        detailTap.isEnabled = false; detailTap.isEnabled = true
        if expanded { expanded = false; setNeedsLayout() }
    }
    private func toggleDetails() -> Bool {
        guard detailEligible, !localLabel.isHidden,
              panelTarget == localLabel.frame else { return false }
        expanded.toggle(); setNeedsLayout(); return true
    }
    @objc private func detailTapped(_ gesture: UITapGestureRecognizer) {
        guard localLabel.frame.insetBy(dx: 2, dy: 2).contains(gesture.location(in: self)) else { return }
        _ = toggleDetails()
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Leave every other pixel to the existing video surface. No enlarged hit target.
        guard detailEligible, !localLabel.isHidden,
              panelTarget == localLabel.frame,
              localLabel.frame.insetBy(dx: 2, dy: 2).contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
    var localRows: [String] = [] { didSet { if oldValue != localRows { setNeedsLayout() } } }
    var localAlarm = false { didSet { if oldValue != localAlarm { setNeedsLayout() } } }
    var configuration = ANTBMSCardConfiguration() { didSet { if oldValue != configuration { collapseDetails(); setNeedsLayout() } } }
    var reservedFrame: CGRect? { didSet { if oldValue != reservedFrame { collapseDetails(); setNeedsLayout() } } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "电池实时信息"
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        // R518 adaptive reserved panel; external compact bitmap is untouched.
        localLabel.numberOfLines = 0
        localLabel.lineBreakMode = .byTruncatingTail
        localLabel.textAlignment = .center
        localLabel.isUserInteractionEnabled = true
        localLabel.addGestureRecognizer(detailTap)
        localLabel.activate = { [weak self] in self?.toggleDetails() ?? false }
        localLabel.isAccessibilityElement = true
        localLabel.clipsToBounds = true
        localLabel.layer.cornerRadius = 12
        localLabel.isHidden = true
        addSubview(localLabel)
        // R518 independent, noninteractive status label; never in external bitmap.
        statusLabel.isUserInteractionEnabled = false
        statusLabel.isAccessibilityElement = true
        statusLabel.accessibilityTraits = .staticText
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        statusLabel.adjustsFontSizeToFitWidth = true
        statusLabel.minimumScaleFactor = 0.6
        statusLabel.clipsToBounds = true
        statusLabel.layer.cornerRadius = 12
        statusLabel.isHidden = true
        addSubview(statusLabel)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if !localLabel.isHidden && panelTarget != localLabel.frame { collapseDetails() }
        if !detailEligible { expanded = false }
        localLabel.accessibilityTraits = detailEligible ? .button : .staticText
        localLabel.accessibilityHint = detailEligible ? "轻点切换电池详情" : nil
        let localRows = expanded ? detailRows : self.localRows
        if let frame = regions?.status {
            statusLabel.frame = frame
            statusLabel.isHidden = false
            statusLabel.backgroundColor = UIColor.black.withAlphaComponent(configuration.background.opacity)
            statusLabel.textColor = statusPanel.state == .reportedAlarm ? .systemOrange : .white
            let font = UIFont.monospacedDigitSystemFont(ofSize: min(20, max(11, frame.height / 5)), weight: .semibold)
            statusLabel.font = font
            let capacity = max(1, Int((frame.height - 4) / ceil(font.lineHeight)))
            let shortTitle: String
            switch statusPanel.state {
            case .unavailable: shortTitle = "无数据"
            case .unknown: shortTitle = "未知"
            case .reportedClear: shortTitle = "未报异常"
            case .reportedAlarm: shortTitle = "告警"
            }
            let title = statusPanel.lines.first ?? shortTitle
            let width = max(0, frame.width - 4)
            func fits(_ line: String) -> Bool { (line as NSString).size(withAttributes: [.font: font]).width <= width }
            let body = statusPanel.lines.dropFirst().filter { fits($0) }
            statusLabel.text = ([fits(title) ? title : shortTitle] + Array(body.prefix(capacity - 1))).joined(separator: "\n")
            statusLabel.accessibilityLabel = statusPanel.lines.joined(separator: "，")
        } else { statusLabel.isHidden = true }
        if reservedFrame != nil {
            imageView.isHidden = true
            guard let target = panelTarget, !localRows.isEmpty else {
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
            // Keep complete metric rows whenever they fit, even in compact mode.
            // Prioritize the alarm header; never truncate a numeric value.
            let font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            let header = localAlarm ? (expanded ? "BMS 告警 · 详情" : "BMS 告警") : (expanded ? "BMS 详情" : localRows[0])
            let capacity = max(0, Int(available.height / ceil(font.lineHeight)) - 1)
            let fitting = body.filter { ($0 as NSString).size(withAttributes: [.font: font]).width <= available.width }
            localLabel.text = ([header] + Array(fitting.prefix(capacity))).joined(separator: "\n")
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

    private weak var normalHost: UIView?
    private var hostConstraints: [NSLayoutConstraint] = []
    func attach(to view: UIView) {
        normalHost = view
        surface.isHidden = true
        moveSurface(to: view)
        cachedConfiguration = nil
    }
    private func moveSurface(to host: UIView) {
        guard surface.superview !== host else { return }
        surface.collapseDetails()
        NSLayoutConstraint.deactivate(hostConstraints)
        surface.removeFromSuperview()
        surface.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(surface)
        hostConstraints = [surface.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: host.trailingAnchor), surface.topAnchor.constraint(equalTo: host.topAnchor),
            surface.bottomAnchor.constraint(equalTo: host.bottomAnchor)]
        NSLayoutConstraint.activate(hostConstraints)
    }
    // R518 host migration: the existing overlay, data and bitmap cache are shared.
    func setLocalComposition(_ placement: CarPlayPanePlacement?, in host: UIView?) {
        if let placement, let host {
            moveSurface(to: host)
            surface.setPhysicalRegions(battery: placement.battery, status: placement.status)
            surface.reservedFrame = placement.battery
        } else {
            surface.setPhysicalRegions(battery: nil, status: nil)
            surface.reservedFrame = nil
            if let normalHost { moveSurface(to: normalHost) }
        }
    }
    func setLocalReservedFrame(_ frame: CGRect?, vertical: Bool = false) {
        surface.reservedVertical = vertical; surface.reservedFrame = frame
    }
    func setReservedInteractionGuard(_ guardBlock: @escaping () -> Bool) { surface.permitsDetails = guardBlock }
    func collapseDetails() { surface.collapseDetails() }
    // Presentation-only suppression: the cached bitmap and external onImage
    // remain active while the home card shows only the CarPlay operation crop.
    func setPreviewCardSuppressed(_ suppressed: Bool) {
        if suppressed { surface.collapseDetails() }
        surface.alpha = suppressed ? 0 : 1
        surface.accessibilityElementsHidden = suppressed
        surface.setNeedsLayout()
    }

    private func clearOutput(configuration: ANTBMSCardConfiguration, notify: Bool) {
        surface.isHidden = true
        cachedText = nil; cachedImage = nil; cachedConfiguration = nil
        surface.imageView.image = nil
        surface.localRows = []; surface.detailRows = []; surface.localAlarm = false
        if notify { onImage?(nil, configuration) }
    }

    /// Clear both the phone preview surface and every active instrument output,
    /// even if the local surface was already hidden when the output mode changed.
    func clearOutput(configuration: ANTBMSCardConfiguration) {
        clearOutput(configuration: configuration, notify: true)
    }

    func update(enabled: Bool, reading: ANTBMSReading?, status: String, configuration: ANTBMSCardConfiguration) {
        surface.statusPanel = ANTBMSStatusPanel(reading: enabled ? reading : nil)
        if !enabled || reading == nil && configuration.lossDisplay == .hidden {
            clearOutput(configuration: configuration, notify: !surface.isHidden)
            return
        }
        let text = reading.map { configuration.lines(for: $0).joined(separator: "\n") + "|\($0.stateCode)|\($0.available.contains("state"))" }
            ?? (configuration.lossDisplay == .legacy ? BMSCardRenderer.lossLines(status: status).joined(separator: "\n") : "电池 · 无实时数据")
        // R518 localRows, adapted to the existing multi-family field formatter.
        // An absent reading never becomes a sample or an all-clear message.
        surface.localRows = reading.map { configuration.localRows(for: $0) }
            ?? (configuration.lossDisplay == .legacy ? BMSCardRenderer.lossLines(status: status) : ["电池 · 无实时数据"])
        surface.detailRows = reading.map { configuration.localRows(for: $0, details: true) } ?? []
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
