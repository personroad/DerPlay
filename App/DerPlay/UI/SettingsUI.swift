import UIKit

/// A pull-down choice with the subset of the UISegmentedControl API the app uses, so a setting can
/// switch from segments to a menu without touching the code that reads it.
final class ChoiceMenu: UIControl {
    struct Group {
        let title: String
        let indices: [Int]
    }
    /// Groups reference the original flat indices, preserving callers and saved selections.
    var leadingGroups: [Group] = [] { didSet { refresh() } }
    var groups: [Group] = [] { didSet { refresh() } }
    private var items: [String]
    private let wrapsTitle: Bool
    private var accessoryWidthLimit: CGFloat = .greatestFiniteMagnitude
    private var disabledItems = Set<Int>()
    private let button = UIButton(type: .system)
    private var gridTitle: String?
    private var gridModelLabel: UILabel?
    var selectedSegmentIndex: Int = 0 { didSet { refresh() } }
    /// Position pickers can reapply the selected corner after a free drag.
    var reappliesSelection = false
    var numberOfSegments: Int { items.count }
    var unselectedTitle = "" { didSet { refresh() } }
    var selectedTitle: String { items.indices.contains(selectedSegmentIndex) ? items[selectedSegmentIndex] : unselectedTitle }

    init(items: [String], wrapsTitle: Bool = false) {
        self.items = items
        self.wrapsTitle = wrapsTitle
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "chevron.up.chevron.down",
                                      withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small))
        configuration.imagePlacement = .trailing; configuration.imagePadding = 4
        configuration.titleLineBreakMode = wrapsTitle ? .byWordWrapping : .byTruncatingTail
        if wrapsTitle { configuration.titleAlignment = .trailing }
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 0)
        button.configuration = configuration
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = wrapsTitle ? 2 : 1
        if wrapsTitle { button.contentHorizontalAlignment = .trailing }
        button.showsMenuAsPrimaryAction = true
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor)])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func setSecondaryInk(_ color: UIColor) {
        button.configuration?.baseForegroundColor = color
    }

    // Brand picker presentation only: retain the same native UIMenu, indices and
    // valueChanged action. The transparent button covers the complete tile.
    func configureBrandTile(title: String, icon: (String, UIColor), traits: UITraitCollection) {
        precondition(gridTitle == nil)
        gridTitle = title
        button.configuration = nil
        button.setTitle(nil, for: .normal)
        button.backgroundColor = .clear
        button.isAccessibilityElement = true
        isAccessibilityElement = false
        button.accessibilityLabel = title
        let artwork = UIImageView(image: SettingsIcon.image(icon.0, icon.1, traits: traits, tileSide: 32))
        artwork.contentMode = .scaleAspectFit
        let name = UILabel()
        name.text = title
        name.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        name.textColor = .label
        let model = UILabel()
        model.font = .preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        model.textColor = .secondaryLabel
        gridModelLabel = model
        for label in [name, model] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            label.isAccessibilityElement = false
        }
        let content = UIStackView(arrangedSubviews: [artwork, name, model])
        content.axis = .vertical
        content.alignment = .center
        content.spacing = 5
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(content, belowSubview: button)
        layer.cornerRadius = 12
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            artwork.widthAnchor.constraint(equalToConstant: 32),
            artwork.heightAnchor.constraint(equalToConstant: 32),
            name.widthAnchor.constraint(equalTo: content.widthAnchor),
            model.widthAnchor.constraint(equalTo: content.widthAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 64)
        ])
        refresh()
    }

    private func refreshBrandTile() {
        guard gridTitle != nil else { return }
        let selected = items.indices.contains(selectedSegmentIndex)
        // Unselected brands show only the brand name, like the approved grid.
        gridModelLabel?.text = selected ? selectedTitle : nil
        gridModelLabel?.isHidden = !selected
        button.accessibilityValue = selectedTitle
        if selected { button.accessibilityTraits.insert(.selected) }
        else { button.accessibilityTraits.remove(.selected) }
        backgroundColor = selected ? .tertiarySystemFill : .clear
        alpha = isEnabled ? 1 : 0.5
    }

    func pendingCopy(selection: Int) -> ChoiceMenu {
        let copy = ChoiceMenu(items: items, wrapsTitle: wrapsTitle)
        copy.leadingGroups = leadingGroups; copy.groups = groups
        copy.unselectedTitle = unselectedTitle; copy.reappliesSelection = reappliesSelection
        for index in disabledItems { copy.setEnabled(false, forSegmentAt: index) }
        copy.selectedSegmentIndex = selection
        return copy
    }

    func replaceItems(_ titles: [String]) {
        items = titles
        refresh()
    }

    func setTitle(_ title: String?, forSegmentAt index: Int) {
        guard items.indices.contains(index) else { return }
        items[index] = title ?? ""; refresh()
    }
    func setEnabled(_ enabled: Bool, forSegmentAt index: Int) {
        if enabled { disabledItems.remove(index) } else { disabledItems.insert(index) }
        refresh()
    }
    override var isEnabled: Bool { didSet { button.isEnabled = isEnabled; refreshBrandTile() } }
    override var intrinsicContentSize: CGSize {
        if gridTitle != nil { return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
        let measured = button.intrinsicContentSize
        guard let configuration = button.configuration else { return measured }
        let font = button.titleLabel?.font ?? .preferredFont(forTextStyle: .body)
        let titleWidth = (selectedTitle as NSString).size(withAttributes: [.font: font]).width
        let insets = configuration.contentInsets
        let imageWidth = configuration.image.map { $0.size.width + configuration.imagePadding } ?? 0
        let width = ceil(titleWidth + insets.leading + insets.trailing + imageWidth + 2)
        let naturalWidth = max(measured.width, width)
        guard wrapsTitle else { return CGSize(width: naturalWidth, height: measured.height) }
        let lineCount: CGFloat = width > accessoryWidthLimit ? 2 : 1
        let height = ceil(font.lineHeight * lineCount + insets.top + insets.bottom)
        return CGSize(width: min(naturalWidth, accessoryWidthLimit), height: lineCount == 1 ? min(height, measured.height) : height)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    func fitAccessory(tableWidth: CGFloat, title: String, hasIcon: Bool) {
        guard wrapsTitle, tableWidth > 0 else { return }
        let font = UIFont.preferredFont(forTextStyle: .body)
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        // Leave room for the grouped table insets, cell margins and the leading icon.
        let reservedWidth = titleWidth + (hasIcon ? 42 : 0) + 114
        accessoryWidthLimit = max(44, tableWidth - reservedWidth)
        invalidateIntrinsicContentSize()
    }

    private func refresh() {
        button.configuration?.title = selectedTitle
        refreshBrandTile()
        func action(_ index: Int) -> UIAction {
            UIAction(title: items[index], attributes: disabledItems.contains(index) ? .disabled : [],
                     state: index == selectedSegmentIndex ? .on : .off) { [weak self] _ in
                guard let self, self.isEnabled, self.items.indices.contains(index),
                      !self.disabledItems.contains(index), self.reappliesSelection || self.selectedSegmentIndex != index else { return }
                self.selectedSegmentIndex = index
                self.sendActions(for: .valueChanged)
            }
        }
        func groupMenu(_ group: Group) -> UIMenu? {
            let indices = group.indices.filter { items.indices.contains($0) }
            guard !indices.isEmpty else { return nil }
            return UIMenu(title: group.title,
                          image: indices.contains(selectedSegmentIndex) ? UIImage(systemName: "checkmark") : nil,
                          options: group.title.isEmpty ? .displayInline : [],
                          children: indices.map(action))
        }
        let grouped = Set((groups + leadingGroups).flatMap(\.indices))
        var children: [UIMenuElement] = items.indices.filter { !grouped.contains($0) }.map(action)
        children.append(contentsOf: groups.compactMap(groupMenu))
        let leading: [UIMenuElement] = leadingGroups.flatMap { group -> [UIMenuElement] in
            if group.title.isEmpty { return group.indices.filter { items.indices.contains($0) }.map(action) }
            return groupMenu(group).map { [$0] } ?? []
        }
        if !leading.isEmpty { children.insert(UIMenu(title: "", options: .displayInline, children: leading), at: 0) }
        button.menu = UIMenu(children: children)
        invalidateIntrinsicContentSize()
        // As a table accessory view the frame is not managed by Auto Layout.
        if gridTitle == nil, let superview { frame.size = intrinsicContentSize; superview.setNeedsLayout() }
    }
}

/// One grouped table row contains the brand tiles, without inter-row separators.
/// Equal-width columns and self-sizing labels avoid fixed-height clipping.
final class InterconnectBrandGrid: UIStackView {
    private let tiles: [ChoiceMenu]
    var hasDisabledTile: Bool { tiles.contains { !$0.isEnabled } }

    init(tiles: [ChoiceMenu], columns: Int) {
        self.tiles = tiles
        super.init(frame: .zero)
        axis = .vertical
        spacing = 8
        let count = max(1, columns)
        for start in stride(from: 0, to: tiles.count, by: count) {
            let row = UIStackView()
            row.axis = .horizontal
            row.alignment = .fill
            row.distribution = .fillEqually
            row.spacing = 8
            for tile in tiles[start..<min(start + count, tiles.count)] { row.addArrangedSubview(tile) }
            while row.arrangedSubviews.count < count {
                let spacer = UIView()
                spacer.isUserInteractionEnabled = false
                spacer.isAccessibilityElement = false
                row.addArrangedSubview(spacer)
            }
            addArrangedSubview(row)
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// A status line whose text changes while a settings page is open; the page re-measures its row.
final class StatusLabel: UILabel {
    static let didChange = Notification.Name("DerPlayStatusLabelDidChange")
    override var text: String? {
        didSet { if text != oldValue { NotificationCenter.default.post(name: Self.didChange, object: self) } }
    }
}

// Compact spacing for the shared glass menu. Keep UIKit's preferred fonts and
// automatic sizing; these metrics are minimums, not fixed heights for multiline rows.
private enum SettingsMenuMetrics {
    static let minimumRowHeight: CGFloat = 52
    static let iconSide: CGFloat = 28
    static let imageToTextPadding: CGFloat = 12
    static let rowVerticalMargin: CGFloat = 8
    static let sectionGapHalf: CGFloat = 12
}

/// Rounded, colored icon tiles in the style of the iOS Settings app.
enum SettingsIcon {
    private static var cache: [String: UIImage] = [:]
    static func image(_ symbol: String, _ color: UIColor, traits: UITraitCollection = .current, tileSide: CGFloat = 32) -> UIImage {
        // Mode selector artwork is independent of the OEM vehicle icon.
        if symbol == "DerPlayModeLocal" || symbol == "DerPlayModeSafari" {
            let key = "modeArtwork|\(symbol)|\(traits.displayScale)|\(tileSide)"
            if let cached = cache[key] { return cached }
            guard let artwork = UIImage(named: symbol) else { return image("globe", color, traits: traits, tileSide: tileSide) }
            let bounds = CGRect(x: 0, y: 0, width: tileSide, height: tileSide)
            let format = UIGraphicsImageRendererFormat()
            format.scale = max(1, traits.displayScale)
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
                UIBezierPath(roundedRect: bounds, cornerRadius: tileSide / 4).addClip()
                artwork.draw(in: bounds)
            }.withRenderingMode(.alwaysOriginal)
            cache[key] = image
            return image
        }
        if symbol.hasPrefix("DerPlayVehicle") {
            let dark = traits.userInterfaceStyle == .dark
            let name = symbol == "DerPlayVehicleScooter"
                ? (dark ? "DerPlayVehicleScooterNight" : "DerPlayVehicleScooter")
                : (symbol == "DerPlayVehicleCar" ? "DerPlayVehicleNight" : symbol)
            if let artwork = UIImage(named: name) {
                let bounds = CGRect(x: 0, y: 0, width: tileSide, height: tileSide)
                let artworkFormat = UIGraphicsImageRendererFormat()
                artworkFormat.scale = max(1, traits.displayScale)
                return UIGraphicsImageRenderer(size: bounds.size, format: artworkFormat).image { _ in
                    UIBezierPath(roundedRect: bounds, cornerRadius: tileSide / 4).addClip()
                    artwork.draw(in: bounds)
                }.withRenderingMode(.alwaysOriginal)
            }
        }
        if symbol.hasPrefix("DerPlayBrand") {
            let key = "brand|\(symbol)|\(traits.displayScale)|\(tileSide)"
            if let cached = cache[key] { return cached }
            guard let logo = UIImage(named: symbol) else { return image("scooter", color, traits: traits, tileSide: tileSide) }
            let size = CGSize(width: tileSide, height: tileSide)
            let bounds = CGRect(origin: .zero, size: size)
            let outlined = ["DerPlayBrandZeeho", "DerPlayBrandCfmoto", "DerPlayBrandEasyConnection", "DerPlayBrandCarlink"].contains(symbol)
            let format = UIGraphicsImageRendererFormat()
            format.scale = max(1, traits.displayScale)
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let shape = UIBezierPath(roundedRect: bounds, cornerRadius: tileSide / 4)
                shape.addClip()
                (outlined ? UIColor.white : symbol == "DerPlayBrandNinebot" ? UIColor.black : symbol == "DerPlayBrandTailing" ? UIColor(red: 0.82, green: 0.09, blue: 0.13, alpha: 1) : UIColor(red: 0, green: 0.48, blue: 0.95, alpha: 1)).setFill()
                shape.fill()
                let scale = min(size.width / logo.size.width, size.height / logo.size.height)
                let fitted = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
                logo.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
                if outlined {
                    UIColor(white: 0.82, alpha: 1).setStroke()
                    let border = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: tileSide / 4 - 0.5)
                    border.lineWidth = 1
                    border.stroke()
                }
            }.withRenderingMode(.alwaysOriginal)
            cache[key] = image
            return image
        }
        // Keep brand artwork above; ordinary SF Symbols use semantic ink on
        // a quiet system tile instead of competing with the playback state colors.
        let ink = UIColor.label.resolvedColor(with: traits)
        let fill = UIColor.tertiarySystemFill.resolvedColor(with: traits)
        let key = "quiet|\(symbol)|\(ink.description)|\(fill.description)|\(traits.displayScale)|\(tileSide)"
        if let cached = cache[key] { return cached }
        let size = CGSize(width: tileSide, height: tileSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, traits.displayScale)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            fill.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: tileSide / 4).fill()
            // Approved menu-only SVG paths: A2 (wireless + car), A (classic front).
            if symbol == "DerPlayInterconnectWirelessCar" || symbol == "DerPlaySettingsClassicFront" {
                let context = UIGraphicsGetCurrentContext()!
                context.saveGState()
                let side = tileSide * 22 / 32
                context.translateBy(x: (tileSide - side) / 2, y: (tileSide - side) / 2)
                context.scaleBy(x: side / 40, y: side / 40)
                ink.setStroke()
                let path = UIBezierPath()
                func line(_ points: [CGPoint]) {
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                if symbol == "DerPlayInterconnectWirelessCar" {
                    // Exact A2 preview: M7 9Q20 -1 33 9 M12 12Q20 6 28 12 M18 15Q20 13 22 15.
                    path.move(to: CGPoint(x: 7, y: 9))
                    path.addQuadCurve(to: CGPoint(x: 33, y: 9), controlPoint: CGPoint(x: 20, y: -1))
                    path.move(to: CGPoint(x: 12, y: 12))
                    path.addQuadCurve(to: CGPoint(x: 28, y: 12), controlPoint: CGPoint(x: 20, y: 6))
                    path.move(to: CGPoint(x: 18, y: 15))
                    path.addQuadCurve(to: CGPoint(x: 22, y: 15), controlPoint: CGPoint(x: 20, y: 13))
                    line([CGPoint(x: 8, y: 24), CGPoint(x: 12, y: 17), CGPoint(x: 28, y: 17), CGPoint(x: 32, y: 24)])
                    line([CGPoint(x: 9, y: 34), CGPoint(x: 9, y: 37)])
                    line([CGPoint(x: 31, y: 34), CGPoint(x: 31, y: 37)])
                    line([CGPoint(x: 10, y: 28), CGPoint(x: 14, y: 28)])
                    line([CGPoint(x: 26, y: 28), CGPoint(x: 30, y: 28)])
                    path.append(UIBezierPath(roundedRect: CGRect(x: 5, y: 24, width: 30, height: 10), cornerRadius: 3))
                } else {
                    line([CGPoint(x: 8, y: 17), CGPoint(x: 12, y: 8), CGPoint(x: 28, y: 8), CGPoint(x: 32, y: 17)])
                    path.append(UIBezierPath(roundedRect: CGRect(x: 5, y: 17, width: 30, height: 13), cornerRadius: 3))
                    line([CGPoint(x: 9, y: 30), CGPoint(x: 9, y: 34)])
                    line([CGPoint(x: 31, y: 30), CGPoint(x: 31, y: 34)])
                    line([CGPoint(x: 10, y: 22), CGPoint(x: 14, y: 22)])
                    line([CGPoint(x: 26, y: 22), CGPoint(x: 30, y: 22)])
                    line([CGPoint(x: 16, y: 26), CGPoint(x: 24, y: 26)])
                }
                path.lineWidth = symbol == "DerPlayInterconnectWirelessCar" ? 1.9 : 1.8
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
                context.restoreGState()
                return
            }
            // Exact approved HD outline; no dependency on SF Symbol availability.
            if symbol == "DerPlayQualityHD" {
                let context = UIGraphicsGetCurrentContext()!
                context.saveGState()
                let side = tileSide * 22 / 32
                context.translateBy(x: (tileSide - side) / 2, y: (tileSide - side) / 2)
                context.scaleBy(x: side / 32, y: side / 32)
                ink.setStroke()
                let outline = UIBezierPath(roundedRect: CGRect(x: 2, y: 6, width: 28, height: 20), cornerRadius: 3)
                outline.lineWidth = 1.8
                outline.stroke()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ink
                ]
                let label = "HD" as NSString
                let measured = label.size(withAttributes: attributes)
                label.draw(at: CGPoint(x: 16 - measured.width / 2, y: 16 - measured.height / 2), withAttributes: attributes)
                context.restoreGState()
                return
            }
            let configuration = UIImage.SymbolConfiguration(pointSize: tileSide / 2, weight: .semibold)
            // A missing SF Symbol must not turn media/geometry settings into a gear.
            let compatibleSymbol: String
            switch symbol {
            case "film.fill": compatibleSymbol = "film"
            case "gauge.with.dots.needle.67percent": compatibleSymbol = "speedometer"
            case "aspectratio.fill": compatibleSymbol = "aspectratio"
            case "rotate.right.fill": compatibleSymbol = "rotate.right"
            default: compatibleSymbol = "gearshape"
            }
            if let glyph = (UIImage(systemName: symbol, withConfiguration: configuration)
                ?? UIImage(systemName: compatibleSymbol, withConfiguration: configuration))?.withTintColor(ink, renderingMode: .alwaysOriginal) {
                let maxGlyphWidth = tileSide * 22 / 32
                let fitted = glyph.size.width > maxGlyphWidth ? CGSize(width: maxGlyphWidth, height: glyph.size.height * maxGlyphWidth / glyph.size.width) : glyph.size
                glyph.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
            }
        }
        let original = image.withRenderingMode(.alwaysOriginal)
        cache[key] = original
        return original
    }
}

// Give native switches room for their system-rendered thumb/highlight.
// The wrapper is transparent, does not scale the switch or intercept its events.
@MainActor private final class SharedGlassSwitchAccessory: UIView {
    init(_ control: UISwitch) {
        let size = control.intrinsicContentSize
        super.init(frame: CGRect(origin: .zero, size: CGSize(width: max(1, size.width) + 12, height: max(1, size.height) + 8)))
        backgroundColor = .clear
        clipsToBounds = false
        isAccessibilityElement = false
        control.translatesAutoresizingMaskIntoConstraints = true
        control.frame = CGRect(x: 6, y: 4, width: size.width, height: size.height)
        control.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        addSubview(control)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

struct SettingsRow {
    enum Kind {
        /// Opens another page.
        case page(() -> UIViewController)
        /// A switch, choice menu or other small control at the trailing edge.
        case control(UIView)
        /// A tappable row.
        case action(() -> Void)
        /// A full-width custom view (text field row, status text, log).
        case view(UIView)
        /// Read-only title and value.
        case info
    }
    var title: String
    var icon: (symbol: String, color: UIColor)?
    var detail: (() -> String?)?
    var kind: Kind
    var previewImage: UIImage? = nil
    var destructive = false
    var opensExternalLink = false
    var checked: (() -> Bool)?
    var onDelete: (() -> Void)?
    var onContextMenu: (() -> UIMenu)?
    var onDetail: (() -> UIViewController)?
    var subtitle: (() -> String?)?
    var attributedSubtitle: (() -> NSAttributedString?)?
    var spaciousGuide = false
    var enabled: (() -> Bool)?
    var isEnabled: Bool { enabled?() ?? true }

    func enabledWhen(_ predicate: @escaping () -> Bool) -> Self {
        var row = self
        row.enabled = predicate
        return row
    }

    static func page(_ title: String, icon: (String, UIColor)? = nil, detail: (() -> String?)? = nil, _ make: @escaping () -> UIViewController) -> Self {
        SettingsRow(title: title, icon: icon, detail: detail, kind: .page(make))
    }
    static func control(_ title: String, icon: (String, UIColor)? = nil, _ control: UIView) -> Self {
        SettingsRow(title: title, icon: icon, kind: .control(control))
    }
    static func action(_ title: String, icon: (String, UIColor)? = nil, destructive: Bool = false, detail: (() -> String?)? = nil,
                       _ run: @escaping () -> Void) -> Self {
        SettingsRow(title: title, icon: icon, detail: detail, kind: .action(run), destructive: destructive)
    }
    static func externalLink(_ title: String, icon: (String, UIColor), detail: String? = nil, _ open: @escaping () -> Void) -> Self {
        SettingsRow(title: title, icon: icon, detail: { detail }, kind: .action(open), opensExternalLink: true)
    }
    static func view(_ view: UIView) -> Self { SettingsRow(title: "", kind: .view(view)) }
    static func info(_ title: String, _ value: String, icon: (String, UIColor)? = nil) -> Self { SettingsRow(title: title, icon: icon, detail: { value }, kind: .info) }
    static func info(_ title: String, icon: (String, UIColor)? = nil, detail: @escaping () -> String?) -> Self {
        SettingsRow(title: title, icon: icon, detail: detail, kind: .info)
    }

    static func guide(_ title: String, icon: (String, UIColor), _ description: String) -> Self {
        SettingsRow(title: title, icon: icon, kind: .info, subtitle: { description })
    }

    static func spacedGuide(_ title: String, icon: (String, UIColor), _ description: String) -> Self {
        var row = guide(title, icon: icon, description)
        row.spaciousGuide = true
        return row
    }

    /// "Title ............ [text field]" as a full-width row.
    static func field(_ title: String, _ field: UITextField, placeholder: String? = nil, icon: (String, UIColor) = ("square.and.pencil", .systemBlue)) -> Self {
        let label = UILabel(); label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.borderStyle = .none; field.textAlignment = .right; field.clearButtonMode = .whileEditing
        // Keep the input inline to avoid squeezing long addresses on compact screens.
        if !field.constraints.contains(where: { $0.identifier == "DerPlayInlineFieldMinimumHeight" }) {
            let minimumHeight = field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimumHeight.identifier = "DerPlayInlineFieldMinimumHeight"
            minimumHeight.isActive = true
        }
        field.autocorrectionType = .no; field.autocapitalizationType = .none
        field.smartQuotesType = .no; field.smartDashesType = .no; field.spellCheckingType = .no
        field.accessibilityLabel = title
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let placeholder { field.placeholder = placeholder }
        field.textColor = .secondaryLabel
        let tile = SettingsFieldIcon(symbol: icon.0, color: icon.1)
        let row = UIStackView(arrangedSubviews: [tile, label, field]); row.spacing = 12; row.alignment = .center
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return .view(row)
    }
    /// Secondary text shown as its own row (live status lines).
    static func note(_ label: UILabel) -> Self {
        label.font = .preferredFont(forTextStyle: .footnote); label.textColor = .secondaryLabel; label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        return .view(label)
    }
}

private final class SettingsFieldIcon: UIImageView {
    private let symbol: String
    private let color: UIColor
    private var tileSide: CGFloat = 32
    private var tileWidth: NSLayoutConstraint!
    private var tileHeight: NSLayoutConstraint!
    init(symbol: String, color: UIColor) {
        self.symbol = symbol; self.color = color
        super.init(frame: .zero)
        tileWidth = widthAnchor.constraint(equalToConstant: tileSide)
        tileHeight = heightAnchor.constraint(equalToConstant: tileSide)
        NSLayoutConstraint.activate([tileWidth, tileHeight])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func useCompactLayout(_ compact: Bool) {
        tileSide = compact ? SettingsMenuMetrics.iconSide : 32
        tileWidth.constant = tileSide
        tileHeight.constant = tileSide
        refresh()
    }
    override func didMoveToWindow() { super.didMoveToWindow(); refresh() }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection); refresh()
    }
    func refresh() { image = SettingsIcon.image(symbol, color, traits: traitCollection, tileSide: tileSide) }
}

struct SettingsSection {
    var header: String?
    var footer: String?
    var rows: [SettingsRow]
    var centered: Bool
    init(_ header: String?, footer: String? = nil, centered: Bool = false, _ rows: [SettingsRow]) {
        self.centered = centered
        self.header = header; self.footer = footer; self.rows = rows
    }
    init(footer: String?, _ rows: [SettingsRow]) { self.init(nil, footer: footer, rows) }
    init(_ rows: [SettingsRow]) { self.init(nil, footer: nil, rows) }
}

/// A runtime-lock notice that preserves the live CarPlay playback control's color.
/// UIKit's UIAlertController dims the entire presenting hierarchy; this overlay instead
/// cuts a visual hole around the persistent start/stop button while still intercepting taps.
private final class RuntimeEditingNoticeOverlay: UIView {
    private let dimmingView = UIView()
    private let dimmingMask = CAShapeLayer()
    private let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let titleLabel = UILabel()
    private weak var highlightedView: UIView?

    init(message: String, highlightedView: UIView?) {
        self.highlightedView = highlightedView
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = message
        accessibilityHint = CWL("轻点任意位置关闭提示")
        accessibilityTraits = .button
        accessibilityViewIsModal = true

        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissNotice))
        dismissTap.cancelsTouchesInView = true
        dismissTap.delaysTouchesBegan = false
        addGestureRecognizer(dismissTap)

        dimmingView.translatesAutoresizingMaskIntoConstraints = false
        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        dimmingView.isUserInteractionEnabled = false
        addSubview(dimmingView)
        NSLayoutConstraint.activate([
            dimmingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dimmingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            dimmingView.topAnchor.constraint(equalTo: topAnchor),
            dimmingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        dimmingMask.fillRule = .evenOdd
        dimmingMask.fillColor = UIColor.white.cgColor
        dimmingView.layer.mask = dimmingMask

        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 32
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        // The full-screen overlay owns every tap, including taps on the notice card
        // and the visually highlighted playback-control cutout.
        card.isUserInteractionEnabled = false
        card.layer.borderWidth = 0.8
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.22
        card.layer.shadowRadius = 22
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(card)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = message
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.isAccessibilityElement = false

        card.contentView.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            titleLabel.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 28),
            titleLabel.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -24),
            titleLabel.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -28)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present(in window: UIWindow) {
        guard superview == nil else { return }
        translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: window.leadingAnchor),
            trailingAnchor.constraint(equalTo: window.trailingAnchor),
            topAnchor.constraint(equalTo: window.topAnchor),
            bottomAnchor.constraint(equalTo: window.bottomAnchor)
        ])
        alpha = 0
        setNeedsLayout()
        layoutIfNeeded()
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.alpha = 1
        }
        UIAccessibility.post(notification: .screenChanged, argument: self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = UIBezierPath(rect: bounds)
        if let highlightedView, highlightedView.window === window,
           !highlightedView.isHidden, highlightedView.alpha > 0.01 {
            let target = highlightedView.convert(highlightedView.bounds, to: self).insetBy(dx: -5, dy: -5)
            if target.width > 0, target.height > 0, target.intersects(bounds) {
                path.append(UIBezierPath(roundedRect: target, cornerRadius: min(target.width, target.height) / 2))
            }
        }
        dimmingMask.frame = dimmingView.bounds
        dimmingMask.path = path.cgPath
    }

    @objc private func dismissNotice() {
        guard superview != nil else { return }
        UIView.animate(withDuration: 0.16, animations: { self.alpha = 0 }) { _ in
            self.removeFromSuperview()
            UIAccessibility.post(notification: .screenChanged, argument: self.highlightedView)
        }
    }

    override func accessibilityActivate() -> Bool {
        dismissNotice()
        return true
    }
}

/// One settings page. Sections are rebuilt each time the page appears, so details stay current.
final class SettingsPageController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private(set) var tableView: UITableView!
    private let balancesRootHeader: Bool
    private var rootContentTop: NSLayoutConstraint?
    private let build: () -> [SettingsSection]
    private var sections: [SettingsSection] = []
    private var cells: [IndexPath: UITableViewCell] = [:]
    private var reloadPending = false
    private var layoutPending = false
    var runtimeEditingLocked: (() -> Bool)?
    var onAppear: (() -> Void)?
    var onLeave: (() -> Void)?

    init(title: String, balancesRootHeader: Bool = false, build: @escaping () -> [SettingsSection]) {
        self.build = build
        self.balancesRootHeader = balancesRootHeader
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        let safe = view.safeAreaLayoutGuide
        // All glass settings pages share a compact header. UIKit owns the title and
        // bar-button centerline; do not add a second title or subtitle view.
        if navigationController is DerPlayGlassNavigationController {
            tableView.sectionHeaderTopPadding = 0
            tableView.estimatedSectionHeaderHeight = 0
            tableView.estimatedSectionFooterHeight = 0
        }
        // Extend the content beneath the native navigation bar on iOS 26 so
        // UIKit can provide the scroll-edge treatment. Older systems keep the safe inset.
        let nativeEdge = navigationController is DerPlayGlassNavigationController && DerPlayGlassPalette.nativeSettingsNavigation
        let top = tableView.topAnchor.constraint(equalTo: nativeEdge ? view.topAnchor : safe.topAnchor)
        rootContentTop = top
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            top,
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        tableView.keyboardDismissMode = .interactive
        navigationItem.largeTitleDisplayMode = .never
        applyGlassSurface()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshCardMaterial), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshCardMaterial), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(statusChanged(_:)), name: StatusLabel.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(editingEnded(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
    }
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        balanceRootHeader()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The native bar can finish its first layout after the page's initial pass.
        balanceRootHeader()
    }
    private func balanceRootHeader() {
        guard !DerPlayGlassPalette.nativeSettingsNavigation, let constraint = rootContentTop,
              let navigation = navigationController as? DerPlayGlassNavigationController,
              navigation.topViewController === self else { return }
        let bar = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: view)
        // Embedded settings start below the card grabber; other modal pages
        // start at their system sheet content top.
        let host = navigation.usesEmbeddedSettings ? navigation.view.superview : navigation.view
        guard let host, bar.height > 0 else { return }
        let headerTop = host.convert(CGPoint(x: host.bounds.minX, y: host.bounds.minY), to: view).y
        let safeTop = view.safeAreaLayoutGuide.layoutFrame.minY
        // Mirror the distance above the native title centerline below it.
        // Account for any safe-area gap already provided by UIKit.
        let gap = max(0, 2 * bar.midY - headerTop - safeTop - tableView.adjustedContentInset.top)
        guard gap.isFinite, gap <= bar.height + 48 else { return }
        if abs(constraint.constant - gap) > 0.5 { constraint.constant = gap }
    }
    // Used by the native root detent measurement; a fixed header inset is not part
    // of UITableView.contentSize and must be counted exactly once.
    var rootHeaderInset: CGFloat { rootContentTop?.constant ?? 0 }
    private var settingsCardColor: UIColor {
        if DerPlayGlassPalette.settingsNeedsOpaqueSurface { return .secondarySystemGroupedBackground }
        return usesSharedMenuInk ? DerPlayGlassPalette.settingsGroupSurface : .clear
    }
    @objc private func refreshCardMaterial() {
        guard isViewLoaded, navigationController is DerPlayGlassNavigationController else { return }
        // Update existing cells without reparenting editing fields.
        applyGlassSurface()
        for cell in cells.values { applyRowSurface(to: cell) }
    }
    private func applyRowSurface(to cell: UITableViewCell) {
        cell.backgroundColor = .clear
        var background = usesSharedMenuInk ? UIBackgroundConfiguration.listGroupedCell() : UIBackgroundConfiguration.clear()
        background.backgroundColor = settingsCardColor
        cell.backgroundConfiguration = background
    }
    private func applyGlassSurface() {
        if navigationController is DerPlayGlassNavigationController {
            if usesSharedMenuInk {
                tableView.rowHeight = UITableView.automaticDimension
                tableView.estimatedRowHeight = SettingsMenuMetrics.minimumRowHeight
            }
            view.backgroundColor = DerPlayGlassPalette.settingsSurface
            tableView.backgroundColor = .clear
            tableView.backgroundView = nil
            tableView.clipsToBounds = true
            tableView.tintColor = .label
            tableView.separatorColor = .separator
            tableView.contentInsetAdjustmentBehavior = .automatic
            edgesForExtendedLayout = DerPlayGlassPalette.nativeSettingsNavigation ? [.top, .bottom] : []
            extendedLayoutIncludesOpaqueBars = false
        }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle || previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { reload() }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyGlassSurface()
        refreshCardMaterial()
        reload()
        onAppear?()
    }
    override func viewWillDisappear(_ animated: Bool) {
        view.endEditing(true)
        super.viewWillDisappear(animated)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onLeave?()
    }
    func reload() {
        guard isViewLoaded, tableView != nil else { return }
        // Reparenting shared fields mid-edit interrupts the cursor and marked text (e.g. Pinyin).
        guard !containsEditingField(tableView) else { reloadPending = true; return }
        reloadPending = false
        // Preserve the visible row's viewport position when the connection root
        // rebuilds its controls and conditional lock footer.
        let preservePosition = balancesRootHeader && !sections.isEmpty
        let anchor = preservePosition ? tableView.indexPathsForVisibleRows?.sorted().first : nil
        let anchorDistance = anchor.map { tableView.rectForRow(at: $0).minY - tableView.contentOffset.y }
        let nextSections = build()
        let sameStructure = sections.count == nextSections.count && zip(sections, nextSections).allSatisfy { pair in
            pair.0.header == pair.1.header && pair.0.rows.map(\.title) == pair.1.rows.map(\.title)
        }
        sections = nextSections; cells.removeAll()
        if sections.contains(where: { $0.centered }) {
            tableView.sectionHeaderTopPadding = 0
            tableView.estimatedSectionHeaderHeight = 0
            tableView.estimatedSectionFooterHeight = 0
        }
        if preservePosition && sameStructure, let anchor, let anchorDistance {
            UIView.performWithoutAnimation {
                tableView.reloadData()
                tableView.layoutIfNeeded()
                let inset = tableView.adjustedContentInset
                let minimum = -inset.top
                let maximum = max(minimum, tableView.contentSize.height - tableView.bounds.height + inset.bottom)
                let y = tableView.rectForRow(at: anchor).minY - anchorDistance
                tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x, y: min(maximum, max(minimum, y))), animated: false)
            }
        } else {
            tableView.reloadData()
        }
    }
    private func containsEditingField(_ view: UIView) -> Bool {
        if let field = view as? UITextField, field.isFirstResponder { return true }
        return view.subviews.contains { containsEditingField($0) }
    }
    @objc private func editingEnded(_ note: Notification) {
        guard let field = note.object as? UITextField, field.isDescendant(of: tableView) else { return }
        // Wait for focus to move to the next field before deciding whether it is safe to rebuild.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.containsEditingField(self.tableView) else { return }
            if self.reloadPending { self.reload() }
            if self.layoutPending {
                self.layoutPending = false
                UIView.performWithoutAnimation { self.tableView.performBatchUpdates(nil) }
            }
        }
    }
    // Only the three embedded roots and their child pages share this ink policy.
    private var usesSharedMenuInk: Bool {
        (navigationController as? DerPlayGlassNavigationController)?.usesEmbeddedSettings == true
    }
    private var menuSecondaryInk: UIColor {
        usesSharedMenuInk ? DerPlayGlassPalette.glassMenuSecondaryInk : .secondaryLabel
    }

    func refreshDetails() {
        for (indexPath, cell) in cells {
            let row = sections[indexPath.section].rows[indexPath.row]
            guard let detail = row.subtitle ?? row.detail,
                  var content = cell.contentConfiguration as? UIListContentConfiguration else { continue }
            content.secondaryText = detail()
            cell.contentConfiguration = content
        }
    }
    @objc private func statusChanged(_ note: Notification) {
        guard let label = note.object as? UIView, label.isDescendant(of: tableView) else { return }
        guard !containsEditingField(tableView) else { layoutPending = true; return }
        UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].header }
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].footer }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if navigationController is DerPlayGlassNavigationController, section == 0, sections[section].header == nil { return .leastNormalMagnitude }
        if usesSharedMenuInk, sections[section].header == nil { return SettingsMenuMetrics.sectionGapHalf }
        return sections[section].centered ? UIFont.preferredFont(forTextStyle: .subheadline).lineHeight + 24 : UITableView.automaticDimension
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if navigationController is DerPlayGlassNavigationController, section == 0, sections[section].header == nil { return UIView() }
        guard sections[section].centered, let title = sections[section].header else { return nil }
        let container = UIView()
        let label = UILabel()
        label.text = title
        label.textColor = menuSecondaryInk
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        if sections[section].footer == nil, sections.indices.contains(section + 1), sections[section + 1].centered { return 0.01 }
        if usesSharedMenuInk, sections[section].footer == nil { return SettingsMenuMetrics.sectionGapHalf }
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let header = view as? UITableViewHeaderFooterView {
            if sections[section].centered { header.textLabel?.textAlignment = .center }
            if usesSharedMenuInk { header.textLabel?.textColor = menuSecondaryInk }
        }
    }
    func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        if let footer = view as? UITableViewHeaderFooterView {
            if sections[section].centered { footer.textLabel?.textAlignment = .center }
            if usesSharedMenuInk { footer.textLabel?.textColor = menuSecondaryInk }
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if let cell = cells[indexPath] { return cell }
        // Controls are shared objects owned by the main screen, so cells are never reused.
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if navigationController is DerPlayGlassNavigationController {
            applyRowSurface(to: cell)
        }
        if case .view(let custom) = row.kind {
            custom.removeFromSuperview()
            if let stack = custom as? UIStackView,
               let tile = stack.arrangedSubviews.first as? SettingsFieldIcon {
                tile.useCompactLayout(usesSharedMenuInk)
                if usesSharedMenuInk {
                    var insets = cell.contentView.directionalLayoutMargins
                    // The text field itself retains its native 44pt minimum.
                    insets.top = 4; insets.bottom = 4
                    cell.contentView.directionalLayoutMargins = insets
                }
            }
            custom.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(custom)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([custom.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                custom.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                custom.topAnchor.constraint(equalTo: margins.topAnchor), custom.bottomAnchor.constraint(equalTo: margins.bottomAnchor)])
        } else {
            let subtitle = row.subtitle?()
            let attributedSubtitle = row.attributedSubtitle?()
            var content = (subtitle == nil && attributedSubtitle == nil) ? UIListContentConfiguration.valueCell() : UIListContentConfiguration.subtitleCell()
            if usesSharedMenuInk {
                var insets = content.directionalLayoutMargins
                insets.top = SettingsMenuMetrics.rowVerticalMargin
                insets.bottom = SettingsMenuMetrics.rowVerticalMargin
                content.directionalLayoutMargins = insets
                content.imageToTextPadding = SettingsMenuMetrics.imageToTextPadding
                // A minimum only: native switches, larger Dynamic Type, wrapped
                // titles/subtitles and previews can grow without compression.
                let minimum = cell.contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsMenuMetrics.minimumRowHeight)
                minimum.priority = .defaultHigh
                minimum.isActive = true
            }
            content.text = row.title
            content.textProperties.numberOfLines = 0
            var richSubtitle = attributedSubtitle
            if attributedSubtitle != nil {
                content.textProperties.font = .preferredFont(forTextStyle: .headline, compatibleWith: tableView.traitCollection)
                content.textToSecondaryTextVerticalPadding = 4
            } else {
                content.secondaryText = subtitle ?? row.detail?()
            }
            if usesSharedMenuInk || subtitle != nil || attributedSubtitle != nil {
                content.secondaryTextProperties.color = menuSecondaryInk
            }
            if subtitle != nil || attributedSubtitle != nil {
                content.secondaryTextProperties.numberOfLines = 0
            }
            if row.spaciousGuide, let subtitle {
                var insets = content.directionalLayoutMargins
                insets.top = 14; insets.bottom = 14
                content.directionalLayoutMargins = insets
                content.textProperties.font = .preferredFont(forTextStyle: .body, compatibleWith: tableView.traitCollection)
                let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: tableView.traitCollection)
                content.secondaryTextProperties.font = font
                content.textToSecondaryTextVerticalPadding = 6
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 3
                richSubtitle = NSAttributedString(string: subtitle, attributes: [
                    .font: font, .foregroundColor: menuSecondaryInk, .paragraphStyle: paragraph
                ])
            }
            let fallback: (String, UIColor) = row.checked != nil ? ("checkmark.circle", .systemBlue) : ("gearshape", .systemGray)
            let icon = row.icon ?? fallback
            // Rasterized SF Symbol tiles must not capture the transient light
            // trait during the first embedded root load.
            let iconTraits = usesSharedMenuInk
                ? UITraitCollection(traitsFrom: [tableView.traitCollection, UITraitCollection(userInterfaceStyle: .dark)])
                : tableView.traitCollection
            content.image = row.previewImage ?? SettingsIcon.image(icon.0, icon.1, traits: iconTraits,
                tileSide: usesSharedMenuInk ? SettingsMenuMetrics.iconSide : 32)
            if row.destructive { content.textProperties.color = .systemRed }
            switch row.kind {
            case .page:
                cell.accessoryType = .disclosureIndicator; cell.selectionStyle = .default
            case .control(let control):
                control.removeFromSuperview()
                if let choice = control as? ChoiceMenu {
                    choice.setSecondaryInk(menuSecondaryInk)
                    choice.fitAccessory(tableWidth: tableView.bounds.width, title: row.title, hasIcon: true)
                }
                control.translatesAutoresizingMaskIntoConstraints = true
                control.sizeToFit()
                if usesSharedMenuInk, let toggle = control as? UISwitch {
                    cell.accessoryView = SharedGlassSwitchAccessory(toggle)
                } else {
                    cell.accessoryView = control
                }
            case .action:
                cell.selectionStyle = .default
                if row.opensExternalLink {
                    let indicator = UIImageView(image: UIImage(systemName: "arrow.up.right"))
                    indicator.tintColor = menuSecondaryInk
                    indicator.sizeToFit()
                    cell.accessoryView = indicator
                    cell.accessibilityHint = CWL("打开外部链接")
                }
                if !row.destructive, row.icon == nil, row.checked == nil { content.textProperties.color = .tintColor }
            case .view, .info:
                break
            }
            if let checked = row.checked { cell.accessoryType = checked() ? .checkmark : .none }
            if row.onDetail != nil, row.isEnabled {
                cell.accessoryType = .detailButton
                if row.checked?() == true {
                    content.secondaryText = "✓ " + CWL("已选用")
                    cell.accessibilityTraits.insert(.selected)
                }
            }
            if !row.isEnabled {
                content.secondaryTextProperties.color = .tertiaryLabel
                cell.selectionStyle = .none
                if case .page = row.kind {
                    cell.accessoryType = .none
                    let indicator = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
                    indicator.tintColor = .tertiaryLabel
                    indicator.sizeToFit()
                    cell.accessoryView = indicator
                }
                cell.accessibilityTraits.insert(.notEnabled)
            }
            if let richSubtitle {
                installRichText(in: cell, row: row, content: content, subtitle: richSubtitle)
            } else {
                cell.contentConfiguration = content
            }
        }
        // Disabled controls keep their native appearance; the cell receives the explanatory tap.
        if runtimeEditingLocked?() == true, hasLockedControl(row) {
            cell.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(lockedControlTapped(_:))))
        }
        cells[indexPath] = cell
        return cell
    }

    // UIListContentConfiguration has plain text only. Keep UIKit's normal
    // cell/accessory and grouped surface, but render rich guide/profile text
    // with native UILabels and a self-sizing stack inside the content view.
    private func installRichText(in cell: UITableViewCell, row: SettingsRow,
                                 content: UIListContentConfiguration, subtitle: NSAttributedString) {
        let titleLabel = UILabel()
        titleLabel.text = row.title
        titleLabel.font = content.textProperties.font
        titleLabel.textColor = content.textProperties.color
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        let subtitleLabel = UILabel()
        subtitleLabel.numberOfLines = 0
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.attributedText = subtitle
        // Attributed runs have individual Dynamic Type fonts. The page's
        // trait-change reload regenerates them rather than scaling twice.
        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = content.textToSecondaryTextVerticalPadding
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let tileSide = usesSharedMenuInk ? SettingsMenuMetrics.iconSide : 32
        let tile = UIImageView(image: content.image)
        tile.contentMode = .scaleAspectFit
        tile.isAccessibilityElement = false
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: tileSide),
            tile.heightAnchor.constraint(equalToConstant: tileSide)
        ])
        let line = UIStackView(arrangedSubviews: [tile, textStack])
        line.axis = .horizontal
        line.alignment = .center
        line.spacing = content.imageToTextPadding
        line.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.directionalLayoutMargins = content.directionalLayoutMargins
        cell.contentView.addSubview(line)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            line.topAnchor.constraint(equalTo: margins.topAnchor),
            line.bottomAnchor.constraint(equalTo: margins.bottomAnchor)
        ])
        // VoiceOver reads the whole row once; native table selection remains.
        titleLabel.isAccessibilityElement = false
        subtitleLabel.isAccessibilityElement = false
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = row.title
        cell.accessibilityValue = subtitle.string
        switch row.kind {
        case .page, .action: cell.accessibilityTraits.insert(.button)
        default: break
        }
        if row.checked?() == true { cell.accessibilityTraits.insert(.selected) }
    }

    private func hasLockedControl(_ row: SettingsRow) -> Bool {
        switch row.kind {
        case .control(let view): return (view as? UIControl)?.isEnabled == false
        case .view(let view):
            if let grid = view as? InterconnectBrandGrid { return grid.hasDisabledTile }
            // Inline text fields are embedded in a stack; don't intercept unrelated custom views.
            guard let stack = view as? UIStackView else { return false }
            return stack.arrangedSubviews.contains { ($0 as? UITextField)?.isEnabled == false }
        default: return false
        }
    }

    @objc private func lockedControlTapped(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, runtimeEditingLocked?() == true,
              let cell = gesture.view as? UITableViewCell,
              let indexPath = tableView.indexPath(for: cell),
              hasLockedControl(sections[indexPath.section].rows[indexPath.row]) else { return }
        showRuntimeEditingNotice()
    }

    private func showRuntimeEditingNotice() {
        guard runtimeEditingLocked?() == true, let window = viewIfLoaded?.window,
              navigationController?.topViewController === self,
              presentedViewController == nil, navigationController?.presentedViewController == nil,
              !window.subviews.contains(where: { $0 is RuntimeEditingNoticeOverlay }) else { return }
        func findPlaybackControl(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "derplay.connection.playback" { return view }
            for child in view.subviews.reversed() {
                if let found = findPlaybackControl(in: child) { return found }
            }
            return nil
        }
        let playbackControl = findPlaybackControl(in: window)
        RuntimeEditingNoticeOverlay(message: CWL("请停止 CarPlay 后再修改"),
                                    highlightedView: playbackControl).present(in: window)
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        let row = sections[indexPath.section].rows[indexPath.row]
        if !row.isEnabled {
            // Read-only information is never editable and should not imply otherwise.
            switch row.kind {
            case .action, .page: showRuntimeEditingNotice()
            default: break
            }
        }
        return sections[indexPath.section].rows[indexPath.row].isEnabled ? indexPath : nil
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        guard row.isEnabled else { return }
        switch row.kind {
        case .page(let make):
            guard let navigation = navigationController, navigation.topViewController === self,
                  navigation.transitionCoordinator == nil else { return }
            view.endEditing(true)
            navigationController?.pushViewController(make(), animated: true)
        case .action(let run):
            view.endEditing(true)
            run()
            if row.checked != nil || row.detail != nil { reload() }
        default: break
        }
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        let row = sections[indexPath.section].rows[indexPath.row]
        guard row.isEnabled, let make = row.onDetail, let navigation = navigationController,
              navigation.topViewController === self, navigation.transitionCoordinator == nil else { return }
        view.endEditing(true)
        navigation.pushViewController(make(), animated: true)
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let make = sections[indexPath.section].rows[indexPath.row].onContextMenu else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in make() }
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let delete = sections[indexPath.section].rows[indexPath.row].onDelete else { return nil }
        let configuration = UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: CWL("删除")) { [weak self] _, _, done in
            guard let self else { done(false); return }
            let title = self.sections[indexPath.section].rows[indexPath.row].title
            let confirmation = UIAlertController(title: CWL("删除“{1}”？", [String(describing: title)]), message: CWL("删除后无法撤销。"), preferredStyle: .alert)
            confirmation.addAction(UIAlertAction(title: CWL("取消"), style: .cancel) { _ in done(false) })
            confirmation.addAction(UIAlertAction(title: CWL("删除"), style: .destructive) { _ in
                delete(); self.reload(); done(true)
            })
            self.present(confirmation, animated: true)
        }])
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }
}
