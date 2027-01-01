// DerPlay presentation layer. No transport, credentials or session ownership.
import UIKit
import SwiftUI
import CoreImage

@MainActor enum DerPlayHaptics {
    static func lightImpact() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

@MainActor enum DerPlayGlassPalette {
    // The home canvas follows the approved deep-crimson player reference in
    // both appearance modes; settings sheets keep their separate neutral tint.
    // Player-reference tone curve: dark tinted top (not pure black), a
    // smooth rise through the preview, then a stable muted crimson lower field.
    // Fixed theme, independent of the live video; no frame sampling or blur.
    static let canvas = UIColor(red: 0.15, green: 0.045, blue: 0.05, alpha: 1)
    // Shared by SwiftUI and the window rotation backing. The lower plateau
    // keeps the controls on one quiet color rather than a continuously brightening ramp.
    static let homeGradientColors: [UIColor] = [
        canvas,
        UIColor(red: 0.19, green: 0.055, blue: 0.065, alpha: 1),
        UIColor(red: 0.29, green: 0.075, blue: 0.09, alpha: 1),
        UIColor(red: 0.43, green: 0.10, blue: 0.12, alpha: 1),
        UIColor(red: 0.54, green: 0.125, blue: 0.145, alpha: 1),
        UIColor(red: 0.58, green: 0.14, blue: 0.16, alpha: 1),
        UIColor(red: 0.58, green: 0.14, blue: 0.16, alpha: 1)
    ]
    static let homeGradientLocations: [CGFloat] = [0, 0.12, 0.25, 0.40, 0.53, 0.64, 1]
    // System material is owned by the outer presentation, not each row/page.
    // Opaque fallback is semantic and follows appearance/accessibility.
    static var settingsNeedsOpaqueSurface: Bool { UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled }
    static var settingsSurface: UIColor { settingsNeedsOpaqueSurface ? .systemGroupedBackground : .clear }
    // Content groups, not a second optical material or a backdrop under glass.
    static var settingsGroupSurface: UIColor {
        settingsNeedsOpaqueSurface ? .secondarySystemGroupedBackground : UIColor.black.withAlphaComponent(0.25)
    }
    // Presets are fixed, original gradients inspired by the reference palette.
    // They are independent of artwork decoding and use the existing compositor.
    static let themePresets: [(id: String, title: String, top: UInt32, bottom: UInt32)] = [
        ("crimson", "绯红", 0x39151B, 0x94262F),
        ("ocean", "海盐蓝", 0x274A60, 0x537C91),
        ("mist", "雾霭灰", 0x414B50, 0x768280),
        ("peach", "蜜桃霞", 0x694443, 0xAE7770),
        ("gold", "暖金", 0x57462B, 0x9A804E),
        ("iris", "鸢尾紫", 0x3E345C, 0x756188),
        ("teal", "湖水青", 0x214C4C, 0x4D817B),
        ("rose", "蔷薇粉", 0x593846, 0x9A667C),
        ("sky", "晴空蓝", 0x294663, 0x637DA8),
        ("sand", "沙丘", 0x51473E, 0x8C7762)
    ]
    // Pure RGB arithmetic must not inherit the palette's main-actor isolation.
    nonisolated static func themeMixedChannel(_ top: UInt32, _ bottom: UInt32, _ shift: UInt32, _ progress: CGFloat) -> CGFloat {
        let start = CGFloat((top >> shift) & 255) / 255
        let end = CGFloat((bottom >> shift) & 255) / 255
        return start * (1-progress) + end * progress
    }
    static func themeColors(_ id: String) -> [UIColor] {
        guard let theme = themePresets.first(where: { $0.id == id }) else { return homeGradientColors }
        return homeGradientLocations.map { location in
            let p = min(1, location / 0.76)
            return UIColor(red: themeMixedChannel(theme.top, theme.bottom, 16, p),
                           green: themeMixedChannel(theme.top, theme.bottom, 8, p),
                           blue: themeMixedChannel(theme.top, theme.bottom, 0, p), alpha: 1)
        }
    }
    // Secondary ink retains hierarchy on the fixed dark Regular menu.
    static let glassMenuSecondaryInk = UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.92 : 0.08, alpha: 1)
    }
    // Menu material and content have a fixed night appearance. No user tint,
    // added backing, or material opacity is used to simulate glass.
    static var embeddedMenuAppearance: UIUserInterfaceStyle { .dark }
    static var nativeSettingsNavigation: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *) { return true }
        #endif
        return false
    }
    static let card = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 0.35, alpha: 0.28) : UIColor(white: 1, alpha: 0.32)
    }
    static let accent = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 0.94, alpha: 1) : UIColor(white: 0.23, alpha: 1)
    }
    static let startGreen = UIColor.systemGreen
    static let stopRed = UIColor.systemRed
    static let refreshYellow = UIColor.systemYellow
    // Keep old SDKs and iOS 16–25 on the original controls.
    static var usesNativeButtonGlass: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            return !UIAccessibility.isReduceTransparencyEnabled
        }
        #endif
        return false
    }
    static func nativeButtonConfiguration(prominent: Bool = false) -> UIButton.Configuration? {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *), usesNativeButtonGlass {
            return prominent ? .prominentGlass() : .glass()
        }
        #endif
        return nil
    }
    static func applyVideoButtonGlass(_ button: UIButton, image: UIImage?) {
        guard var configuration = nativeButtonConfiguration() else {
            button.configuration = nil
            button.setImage(image, for: .normal)
            button.tintColor = .white
            button.backgroundColor = UIAccessibility.isReduceTransparencyEnabled ? .black : UIColor.black.withAlphaComponent(0.55)
            return
        }
        configuration.cornerStyle = .capsule
        configuration.image = image
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        button.overrideUserInterfaceStyle = .dark
        button.backgroundColor = .clear
        button.layer.borderWidth = 0
        button.layer.shadowOpacity = 0
        button.configuration = configuration
    }
    static func shadow(_ view: UIView, radius: CGFloat = 16, offset: CGFloat = 8) {
        view.layer.masksToBounds = false
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = view.traitCollection.userInterfaceStyle == .dark ? 0.65 : 0.32
        view.layer.shadowRadius = radius
        view.layer.shadowOffset = CGSize(width: 0, height: offset)
    }
    // R161: preview cards only; leave other glass surfaces unchanged.
    static func previewShadow(_ view: UIView) {
        // Use a broad, soft dark shadow like the reference album cover.
        // The existing rounded shadowPath tracks the preview geometry; the
        // video stays clipped independently, without a glow, outline or bezel.
        shadow(view, radius: 16, offset: 8)
        view.layer.shadowOpacity = 0.68
    }
    static func styleAction(_ button: UIButton, radius: CGFloat = 23) {
        button.configuration?.cornerStyle = .fixed
        button.configuration?.background.cornerRadius = radius
        button.configuration?.background.backgroundColor = card
        button.configuration?.background.strokeColor = UIColor.white.withAlphaComponent(0.12)
        button.configuration?.background.strokeWidth = 0.7
        button.configuration?.baseForegroundColor = accent
        shadow(button, radius: 12, offset: 6)
    }
    static func decorate(_ view: UIView, radius: CGFloat) {
        view.backgroundColor = card
        view.layer.cornerRadius = radius
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 0.6
        view.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        shadow(view)
    }
}

// One native glass surface for the home controls. Do not fake optical edges.
// The controls remain siblings so the fixed playback slot retains its geometry.
@MainActor final class DerPlayHomeControlCard: UIView {
    private let material = UIVisualEffectView(effect: nil)
    private let radius: CGFloat = 32
    private var settingsExpanded = false
    private var materialTransitionActive = false
    private var nativeRegular: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        material.isUserInteractionEnabled = false
        material.translatesAutoresizingMaskIntoConstraints = true
        material.autoresizingMask = []
        // Both frames are owned by the same geometry transaction, not an
        // independent Auto Layout pass during interactive resize.
        material.overrideUserInterfaceStyle = .dark
        addSubview(material)
        material.frame = bounds
        NotificationCenter.default.addObserver(self, selector: #selector(refreshMaterial),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshMaterial),
            name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        refreshMaterial()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func refreshGlassStyle() { refreshMaterial() }

    func setSurfaceFrame(_ frame: CGRect) {
        self.frame = frame
        material.frame = bounds
        material.layoutIfNeeded()
    }

    // The same effect view and corner configuration survive both endpoints.
    // Call from the geometry animator, never before its first frame.
    func beginMaterialTransition() {
        materialTransitionActive = true
    }
    func setSettingsExpanded(_ expanded: Bool) {
        guard settingsExpanded != expanded else { return }
        settingsExpanded = expanded
        applyMaterial()
    }
    func endMaterialTransition(expanded: Bool) {
        settingsExpanded = expanded
        materialTransitionActive = false
        // Reconcile the final effect, including an accessibility change during motion.
        applyMaterial()
    }

    @objc private func refreshMaterial() {
        guard !materialTransitionActive else { return }
        applyMaterial()
    }

    private func applyMaterial() {
        let reduced = DerPlayGlassPalette.settingsNeedsOpaqueSurface
        backgroundColor = .clear
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *), !reduced {
            let regular = settingsExpanded
            if nativeRegular == nil {
                material.clipsToBounds = false
                material.cornerConfiguration = .corners(radius: .fixed(Double(radius)))
            }
            if nativeRegular != regular {
                let glass = UIGlassEffect(style: regular ? .regular : .clear)
                material.effect = glass
                nativeRegular = regular
            }
            return
        }
        #endif
        // Older OS / accessibility fallback only; same radius at both endpoints.
        nativeRegular = nil
        material.layer.cornerRadius = radius
        material.layer.cornerCurve = .continuous
        material.clipsToBounds = true
        material.effect = reduced ? nil : (settingsExpanded ? UIBlurEffect(style: .systemMaterialDark) : UIBlurEffect(style: .systemThinMaterialDark))
        backgroundColor = reduced ? UIColor(white: 0.22, alpha: 1) : .clear
    }
}

@MainActor final class DerPlayHomeConnectionProgressView: UIView {
    private let trackView = UIView()
    private let fillView = UIView()
    private let shimmer = CAGradientLayer()
    private var fillWidthConstraint: NSLayoutConstraint?
    private var shimmerAnimationKey = "derplay.home.progress.shimmer"
    private(set) var progress: CGFloat = 0
    private(set) var connected = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        trackView.translatesAutoresizingMaskIntoConstraints = false
        fillView.translatesAutoresizingMaskIntoConstraints = false
        trackView.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        trackView.layer.cornerRadius = 3
        trackView.layer.cornerCurve = .continuous
        trackView.clipsToBounds = true
        fillView.backgroundColor = UIColor.white.withAlphaComponent(0.78)
        fillView.layer.cornerRadius = 3
        fillView.layer.cornerCurve = .continuous
        fillView.clipsToBounds = true
        addSubview(trackView)
        trackView.addSubview(fillView)
        fillView.layer.addSublayer(shimmer)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 6),
            trackView.topAnchor.constraint(equalTo: topAnchor),
            trackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            trackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            trackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            fillView.topAnchor.constraint(equalTo: trackView.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackView.bottomAnchor),
            fillView.leadingAnchor.constraint(equalTo: trackView.leadingAnchor)
        ])
        let fillWidthConstraint = fillView.widthAnchor.constraint(equalToConstant: 0)
        fillWidthConstraint.isActive = true
        self.fillWidthConstraint = fillWidthConstraint
        shimmer.colors = [UIColor.clear.cgColor, UIColor.white.withAlphaComponent(0.95).cgColor, UIColor.clear.cgColor]
        shimmer.locations = [0, 0.5, 1]
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.cornerRadius = 3
        layer.cornerCurve = .continuous
        clipsToBounds = false
        alpha = 0.94
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func set(progress: CGFloat, connected: Bool, animated: Bool) {
        let clamped = max(0, min(1, progress.isFinite ? progress : 0))
        guard self.progress != clamped || self.connected != connected else { return }
        self.progress = clamped
        self.connected = connected
        let apply = {
            self.fillWidthConstraint?.constant = self.trackView.bounds.width * clamped
            self.fillView.alpha = clamped <= 0.001 ? 0 : 1
            self.fillView.backgroundColor = connected
                ? UIColor.white.withAlphaComponent(0.48)
                : UIColor.white.withAlphaComponent(0.78)
            self.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut], animations: apply)
        } else {
            UIView.performWithoutAnimation(apply)
        }
        updateShimmer()
        accessibilityValue = connected ? CWL("连接完成") : (clamped == 0 ? CWL("未连接") : CWL("连接中"))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        trackView.layer.cornerRadius = bounds.height / 2
        fillView.layer.cornerRadius = bounds.height / 2
        shimmer.frame = CGRect(x: -bounds.width, y: 0, width: bounds.width * 2.2, height: bounds.height)
        fillWidthConstraint?.constant = trackView.bounds.width * progress
    }

    private func updateShimmer() {
        shimmer.removeAnimation(forKey: shimmerAnimationKey)
        shimmer.isHidden = !connected || progress < 0.99 || UIAccessibility.isReduceMotionEnabled
        guard !shimmer.isHidden else { return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = -bounds.width
        animation.toValue = bounds.width
        animation.duration = 1.1
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        shimmer.add(animation, forKey: shimmerAnimationKey)
    }
}

/// The app preference must not override UIWindow or its navigation controller:
/// their traits remain the unmodified system appearance source for CarPlay.
/// A window-level copy of the home canvas. During native scene rotation the
/// root SwiftUI backdrop can briefly be between old and new bounds; this layer
/// keeps the exposed window backing on the same gradient instead of revealing
/// UIWindow's flat fallback color at the edges.
@MainActor final class DerPlayWindowBackdropView: UIView {
    private let baseGradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        isOpaque = true
        backgroundColor = DerPlayGlassPalette.canvas
        baseGradient.startPoint = CGPoint(x: 0, y: 0)
        baseGradient.endPoint = CGPoint(x: 0, y: 1)
        layer.addSublayer(baseGradient)
        updateGradientColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseGradient.frame = bounds
        updateGradientColors()
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateGradientColors()
        }
    }

    private func updateGradientColors() {
        baseGradient.colors = DerPlayGlassPalette.homeGradientColors.map { $0.cgColor }
        baseGradient.locations = DerPlayGlassPalette.homeGradientLocations.map { NSNumber(value: Double($0)) }
    }
}

@MainActor struct DerPlayGlassBackdrop: View {
    @ObservedObject var state: DerPlayGlassDashboardState
    let onTitleOpacity: (CGFloat) -> Void

    var body: some View {
        DerPlayBackdropBridge(backdrop: state.backdrop, onTitleOpacity: onTitleOpacity)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

// Each complete backdrop is opaque before it enters the transition. Only the
// incoming surface fades; the outgoing surface stays fully opaque underneath.
// Avoid SwiftUI identity/opacity transitions on both surfaces (which expose the
// fixed red canvas and dim the composite in the middle of a track change).
@MainActor private struct DerPlayBackdropBridge: UIViewRepresentable {
    let backdrop: DerPlayGlassDashboardState.Backdrop
    let onTitleOpacity: (CGFloat) -> Void
    func makeUIView(context: Context) -> DerPlayBackdropCompositor {
        let view = DerPlayBackdropCompositor()
        view.onTitleOpacity = onTitleOpacity
        view.show(backdrop, animated: false)
        return view
    }
    func updateUIView(_ uiView: DerPlayBackdropCompositor, context: Context) {
        uiView.onTitleOpacity = onTitleOpacity
        uiView.show(backdrop, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

// UI-11–15: artwork-only color field, not a fixed vertical gradient.
// Pure arithmetic is exercised by the portable Swift regression gate.
private enum DerPlayArtworkColorField {
    static func normalized(_ bytes: [UInt8]) -> [UInt8] {
        guard !bytes.isEmpty, bytes.count % 4 == 0 else { return [] }
        func linear(_ byte: UInt8) -> Double {
            let v = Double(byte) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        func encode(_ v: Double) -> UInt8 {
            let c = min(1, max(0, v))
            let encoded = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return UInt8(min(255, max(0, (encoded * 255).rounded())))
        }
        func luminance(_ c: [Double]) -> Double { 0.2126*c[0] + 0.7152*c[1] + 0.0722*c[2] }
        let samples = stride(from: 0, to: bytes.count, by: 4).map { i in
            [linear(bytes[i]), linear(bytes[i+1]), linear(bytes[i+2])]
        }
        let mean = samples.reduce(0.0) { $0 + luminance($1) } / Double(samples.count)
        // Shared target exposure, mild local contrast; no top/bottom bias.
        let target = 0.075 + 0.08 * sqrt(mean)
        var output = [UInt8](); output.reserveCapacity(bytes.count)
        for color in samples {
            let light = luminance(color)
            let localContrast = max(-0.012, min(0.012, 0.045 * (light - mean)))
            let desired = min(0.18, max(0.045, target + localContrast))
            let scaled = color.map { $0 * desired / max(light, 0.00001) }
            // Lift extremely dark regions without dividing by zero or adding a hue.
            let strength = min(0.88, light / 0.012)
            var chroma = scaled.map { ($0 - desired) * strength }
            // Compress out-of-gamut chroma around the target luminance.
            let upper = chroma.max() ?? 0, lower = chroma.min() ?? 0
            let gamut = min(1, min(upper > 0 ? (1 - desired) / upper : 1,
                                   lower < 0 ? desired / -lower : 1))
            chroma = chroma.map { $0 * gamut }
            output.append(contentsOf: chroma.map { encode(desired + $0) })
            output.append(255)
        }
        return output
    }
}

@MainActor private final class DerPlayBackdropSurface: UIView {
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    private let artwork = UIImageView()
    private let gradient = CAGradientLayer()
    let backdropID: UUID
    private(set) var titleOpacity: CGFloat = 0.72

    init(_ backdrop: DerPlayGlassDashboardState.Backdrop) {
        backdropID = backdrop.id
        super.init(frame: .zero)
        let colors = backdrop.colors.count == DerPlayGlassPalette.homeGradientLocations.count
            ? backdrop.colors : DerPlayGlassPalette.homeGradientColors
        // A failed artwork render remains neutral, never reveals the red fallback.
        backgroundColor = backdrop.image == nil ? (colors.last ?? .black) : UIColor(white: 0.32, alpha: 1)
        isOpaque = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.allowsGroupOpacity = true
        // Stretch the abstract color field (not the original photo) across the
        // viewport so the lateral color distribution survives portrait layout.
        artwork.contentMode = .scaleToFill
        artwork.clipsToBounds = true
        artwork.image = backdrop.image.flatMap { image in
            Self.blurredArtwork(image) { maximumLuma in
                // Use the actual normalized color field, not the raw cover.
                // Higher luminance needs more opaque white for legibility.
                self.titleOpacity = CGFloat(0.60 + 0.20 * min(1, max(0, (maximumLuma - 55) / 65)))
            }
        }
        addSubview(artwork)
        // Original crimson is ONLY the no-image fallback.
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.colors = colors.map { $0.cgColor }
        gradient.locations = DerPlayGlassPalette.homeGradientLocations.map { NSNumber(value: Double($0)) }
        gradient.isHidden = backdrop.image != nil
        layer.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artwork.frame = bounds
        gradient.frame = bounds
        CATransaction.commit()
    }

    private static func blurredArtwork(_ image: UIImage, onLuminance: (Double) -> Void) -> UIImage? {
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            LocalDiagnosticLog.append(String(format: "Artwork backdrop render mainMs=%.1f", (ProcessInfo.processInfo.systemUptime - started) * 1000))
        }
        // A bounded 8×8 color field samples both axes. Normalize UIImage
        // orientation before extracting, with opaque neutral for alpha images.
        let side = 8
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.32, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = sample.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info) else { return false }
            context.draw(cg, in: CGRect(origin: .zero, size: size))
            return true
        }
        guard drawn else { return nil }
        let normalized = DerPlayArtworkColorField.normalized(pixels)
        // Log the actual produced field (not a visual prediction or the source cover).
        let luminances = stride(from: 0, to: normalized.count, by: 4).map { i in
            0.2126 * Double(normalized[i]) + 0.7152 * Double(normalized[i+1]) + 0.0722 * Double(normalized[i+2])
        }
        if let minimum = luminances.min(), let maximum = luminances.max() {
            onLuminance(maximum)
            LocalDiagnosticLog.append(String(format: "Artwork backdrop v251 field=8x8 luma8 min=%.1f max=%.1f", minimum, maximum))
        }
        guard let provider = CGDataProvider(data: Data(normalized) as CFData),
              let field = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: side * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let expanded = CIImage(cgImage: field).transformed(by: CGAffineTransform(scaleX: 32, y: 32))
        let result = expanded.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 22])
            .cropped(to: expanded.extent)
        guard let output = imageContext.createCGImage(result, from: expanded.extent, format: .RGBA8, colorSpace: space) else { return nil }
        return UIImage(cgImage: output)
    }
}

@MainActor private final class DerPlayBackdropCompositor: UIView {
    private var displayed: DerPlayBackdropSurface?
    private var incoming: DerPlayBackdropSurface?
    private var animator: UIViewPropertyAnimator?
    private var pending: DerPlayGlassDashboardState.Backdrop?
    private var requestedID: UUID?
    var onTitleOpacity: ((CGFloat) -> Void)?

    private func updateTitleOpacity(_ opacity: CGFloat) {
        onTitleOpacity?(UIAccessibility.isDarkerSystemColorsEnabled || UIAccessibility.isReduceTransparencyEnabled ? 1 : opacity)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        displayed?.frame = bounds
        incoming?.frame = bounds
    }

    func show(_ backdrop: DerPlayGlassDashboardState.Backdrop, animated: Bool) {
        guard requestedID != backdrop.id else { return }
        requestedID = backdrop.id
        if !animated || displayed == nil {
            animator?.stopAnimation(true)
            animator = nil; pending = nil
            incoming?.removeFromSuperview(); incoming = nil
            displayed?.removeFromSuperview()
            let next = DerPlayBackdropSurface(backdrop)
            next.frame = bounds
            addSubview(next)
            displayed = next
            updateTitleOpacity(next.titleOpacity)
            return
        }
        // While a transition is visible, coalesce rapid metadata changes to
        // the latest requested cover. Do not reset opacity mid-animation.
        if animator != nil { pending = backdrop; return }
        beginTransition(to: backdrop)
    }

    private func beginTransition(to backdrop: DerPlayGlassDashboardState.Backdrop) {
        guard let old = displayed, old.backdropID != backdrop.id else { return }
        let next = DerPlayBackdropSurface(backdrop)
        next.frame = bounds
        next.alpha = 0
        addSubview(next)
        incoming = next
        next.layoutIfNeeded()
        LocalDiagnosticLog.append("Artwork backdrop v251 transition start duration=0.8 opaqueBase=true")
        let animation = UIViewPropertyAnimator(duration: 0.8, curve: .easeInOut) {
            next.alpha = 1
            self.updateTitleOpacity(next.titleOpacity)
        }
        animator = animation
        animation.addCompletion { [weak self, weak next] _ in
            guard let self, let next, self.incoming === next else { return }
            next.alpha = 1
            old.removeFromSuperview()
            self.displayed = next
            self.incoming = nil
            self.animator = nil
            LocalDiagnosticLog.append("Artwork backdrop v251 transition end")
            if let queued = self.pending {
                self.pending = nil
                if UIAccessibility.isReduceMotionEnabled {
                    self.requestedID = nil
                    self.show(queued, animated: false)
                } else {
                    self.beginTransition(to: queued)
                }
            }
        }
        animation.startAnimation()
    }
}

@MainActor final class DerPlayGlassDashboardState: ObservableObject {
    struct Content: Equatable {
        var statusLines: [String] = []
        var showsIdleLyrics = false
        var needsCertificate = false
        var browserCopyAddress: String?
        var browserCopyAddressLabel: String?
        var browserAddressCopied = false
    }
    @Published var mode = ""
    @Published var splitPreview = false
    @Published var informationLayout = DerPlayHomeElasticLayout.Information(rows: 1, rowHeight: 32, actionHeight: 44, actionCount: 0)
    @Published var locked = false
    @Published var content = Content()
    struct Backdrop {
        let id = UUID()
        let image: UIImage?
        let colors: [UIColor]
    }
    @Published var backdrop = Backdrop(image: nil, colors: DerPlayGlassPalette.homeGradientColors)
    var statusLines: [String] { content.statusLines }
    var scrollingLines: [String] {
        if content.showsIdleLyrics { return DerPlayHomeViewModel.idleLyrics }
        return statusLines.filter { !(needsCertificate && $0 == CWL("需要导入 MFi 证书")) }
    }
    var needsCertificate: Bool { content.needsCertificate }
    var browserCopyAddress: String? { content.browserCopyAddress }
    var browserCopyAddressLabel: String? { content.browserCopyAddressLabel }
    var browserAddressCopied: Bool {
        get { content.browserAddressCopied }
        set { if content.browserAddressCopied != newValue { content.browserAddressCopied = newValue } }
    }
}

private extension UIView {
    func firstSubview<T: UIView>(of type: T.Type) -> T? {
        if let view = self as? T { return view }
        for subview in subviews {
            if let match = subview.firstSubview(of: type) { return match }
        }
        return nil
    }
}

// The status belongs to the scroll column; the icon-only navigation actions
// sit on the shared player material card. No extra glass or visible labels.
@MainActor struct DerPlayHomeSettingsDock: View {
    @ObservedObject var state: DerPlayGlassDashboardState
    let isConnection: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isConnection ? "slider.horizontal.3" : "gearshape")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color.white)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(isConnection ? CWL("连接设置") : CWL("通用设置")))
        .accessibilityIdentifier(isConnection ? "derplay.home.connection" : "derplay.home.settings")
        .accessibilityValue(Text(isConnection ? state.mode : ""))
    }
}

// Keep the exact text and its natural single-line width. The overlay is
// clipped to the row, so measuring/scrolling never changes its layout height.
private struct HomeMarqueeWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

@MainActor private struct DerPlayHomeMarquee: View {
    let text: String
    let font: Font
    var color: Color = .white.opacity(0.78)
    var fast = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var textWidth: CGFloat = 0
    @State private var startedAt = Date()

    private var line: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1)
    }

    private func offset(at date: Date, overflow: CGFloat) -> CGFloat {
        let hold = fast ? 0.15 : 0.8
        let travel = fast ? 2.1 : max(0.4, Double(overflow) / 32)
        let period = hold * 2 + travel + 0.3
        let elapsed = max(0, date.timeIntervalSince(startedAt)).truncatingRemainder(dividingBy: period)
        return -overflow * CGFloat(min(1, max(0, (elapsed - hold) / travel)))
    }

    var body: some View {
        line.hidden()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .center)
            .overlay {
                GeometryReader { proxy in
                    let overflow = max(0, textWidth - proxy.size.width)
                    ZStack(alignment: .center) {
                        line.fixedSize(horizontal: true, vertical: false)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: HomeMarqueeWidthKey.self, value: geometry.size.width)
                                }
                            }
                            .hidden()
                        if overflow > 0.5 {
                            if reduceMotion {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    line.fixedSize(horizontal: true, vertical: false)
                                }
                            } else {
                                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: scenePhase != .active)) { context in
                                    line.fixedSize(horizontal: true, vertical: false)
                                        .offset(x: offset(at: context.date, overflow: overflow))
                                        .frame(width: proxy.size.width, alignment: .leading)
                                }
                            }
                        } else {
                            line.fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                    .clipped()
                }
            }
            .onPreferenceChange(HomeMarqueeWidthKey.self) { textWidth = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
    }
}

// One bounded, lyric-style viewport for idle and live status. The UIKit layout
// selects whole rows, while the time-based offsets never affect its geometry.
@MainActor private struct DerPlayInformationLyrics: View {
    let lines: [String]
    let rowCount: Int
    let rowHeight: CGFloat
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    private var viewportHeight: CGFloat { CGFloat(rowCount) * rowHeight }

    private func line(_ text: String) -> some View {
        DerPlayHomeMarquee(text: text, font: .subheadline.weight(.medium), color: .white.opacity(0.86), fast: true)
            .frame(maxWidth: .infinity)
            .frame(height: rowHeight)
    }

    private func frame(at date: Date) -> some View {
        let position = DerPlayHomeViewModel.informationPosition(elapsed: date.timeIntervalSince(startedAt), lineCount: lines.count)
        let progress = reduceMotion ? 0 : CGFloat(position.progress)
        return ZStack {
            ForEach(-1...rowCount, id: \.self) { relative in
                let index = ((position.index + relative) % lines.count + lines.count) % lines.count
                let distance = CGFloat(relative) - progress - CGFloat(rowCount - 1) / 2
                line(lines[index])
                    .id(index)
                    .offset(y: distance * rowHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: viewportHeight)
        .clipped()
        .mask {
            let edge = min(0.5, 0.35 / CGFloat(max(1, rowCount)))
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black, location: edge),
                                   .init(color: .black, location: 1 - edge),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    var body: some View {
        Group {
            if lines.count == 1 {
                line(lines[0])
            } else if !lines.isEmpty && rowCount > 0 {
                TimelineView(.animation(minimumInterval: reduceMotion ? DerPlayHomeViewModel.idleLyricInterval : 1.0 / 30.0,
                                        paused: scenePhase != .active)) { context in
                    frame(at: context.date)
                }
            }
        }
        .frame(height: viewportHeight)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(lines.joined(separator: "\n")))
    }
}

@MainActor struct DerPlayGlassDashboard: View {
    @ObservedObject var state: DerPlayGlassDashboardState
    let importCertificate: () -> Void
    let copyBrowserAddress: (String) -> Void

    var body: some View {
        let layout = state.informationLayout
        VStack(spacing: 0) {
            if layout.rows > 0 && !state.scrollingLines.isEmpty {
                DerPlayInformationLyrics(lines: state.scrollingLines, rowCount: layout.rows, rowHeight: layout.rowHeight)
                    .id(state.scrollingLines)
            }
            // Real actions never ride the lyric carousel or disappear behind
            // its edge mask. Preserve their labels, hit targets and callbacks.
            if state.needsCertificate {
                Button(action: importCertificate) {
                    DerPlayHomeMarquee(text: CWL("需要导入 MFi 证书"), font: .subheadline)
                        .padding(.horizontal, 16)
                        .overlay(alignment: .trailing) {
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(maxWidth: .infinity, minHeight: layout.actionHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let address = state.browserCopyAddress, let label = state.browserCopyAddressLabel {
                Button {
                    copyBrowserAddress(address)
                } label: {
                    DerPlayHomeMarquee(text: state.browserAddressCopied ? CWL("访问地址已复制") : label, font: .subheadline)
                        .frame(maxWidth: .infinity, minHeight: layout.actionHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(CWL("复制访问地址"))
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
               alignment: .center)
        .clipped()
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}

// A bar item can otherwise compress an image-only glass button to a shallow pill.
// Supply a square intrinsic size as well as the explicit layout constraints.
@MainActor private final class DerPlayCircularPlaybackButton: UIButton {
    override var intrinsicContentSize: CGSize { CGSize(width: 44, height: 44) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }
}

// A native navigation stack hosted inside ONE system sheet. Keep legacy page lifecycles,
// controls, alerts, file pickers, keyboard and callbacks intact.
final class DerPlayGlassNavigationController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    var onClose: (() -> Void)?
    var canRequestBack: (() -> Bool)?
    private var menuNavigationGeneration = 0
    var onContentHeightChanged: (() -> Void)?
    var usesEmbeddedSettings = false
    private var contentHeight: CGFloat = 0
    private var lastResolvedHeight: CGFloat?
    private var heightLocked = false
    private var detentUpdatePending = false

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func resolvedHeight(maximum: CGFloat) -> CGFloat {
        let limit = maximum * 0.86
        // Once deeper navigation begins, retain the last resolved sheet height.
        // Only a changed container size (rotation, multitasking) may clamp it.
        if heightLocked { return min(limit, lastResolvedHeight ?? limit) }
        let height = contentHeight > 0 ? min(limit, max(240, contentHeight)) : limit
        lastResolvedHeight = height
        return height
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Measure the initial root only. Child pages scroll inside the existing sheet.
        guard !heightLocked, viewControllers.count == 1,
              let page = topViewController as? SettingsPageController, let table = page.tableView else { return }
        let height = table.contentSize.height + navigationBar.bounds.height + page.rootHeaderInset + 32
        guard height.isFinite, height > 80, abs(height - contentHeight) > 12 else { return }
        contentHeight = height
        guard !detentUpdatePending else { return }
        detentUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.detentUpdatePending = false
            // A queued root layout pass must never resize a push/pop transition.
            guard !self.heightLocked, self.viewControllers.count == 1 else { return }
            self.sheetPresentationController?.invalidateDetents()
            self.onContentHeightChanged?()
        }
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(refreshNavigationMaterials), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshNavigationMaterials), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        if viewControllers.count > 1 { heightLocked = true }
        view.tintColor = .label
        navigationBar.tintColor = .label
        navigationBar.prefersLargeTitles = false
        additionalSafeAreaInsets.top = 8
        configureMenuBackGestures()
        // UIKit owns the modal sheet material. The embedded connection sheet
        // owns one system content material below this transparent navigation.
        view.backgroundColor = DerPlayGlassPalette.settingsSurface
        navigationBar.isTranslucent = true
        configureLegacyBarAppearance()
        if let topViewController {
            applySharedAppearance(to: topViewController)
            clearTrailingPlaybackControls(on: topViewController)
            installBack(on: topViewController)
        }
    }
    // Native navigation animations and interactive edge-back in the shared material.
    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        heightLocked = true
        if usesEmbeddedSettings { viewController.overrideUserInterfaceStyle = .dark }
        viewController.view.backgroundColor = DerPlayGlassPalette.settingsSurface
        super.pushViewController(viewController, animated: animated)
    }
    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        menuNavigationGeneration &+= 1
        configureMenuBackGestures()
    }
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        menuNavigationGeneration &+= 1
        if usesEmbeddedSettings { configureMenuBackGestures() }
        // Keep the same sheet position for every push, pop and interactive back.
        // Do not reset the height even after returning to the root.
        if viewController !== viewControllers.first { heightLocked = true }
        applySharedAppearance(to: viewController)
        clearTrailingPlaybackControls(on: viewController)
        installBack(on: viewController)
    }
    private func configureLegacyBarAppearance() {
        // iOS 26 owns the default bar appearance and its scroll edge effect.
        // A custom UINavigationBarAppearance can mask that system effect.
        guard !DerPlayGlassPalette.nativeSettingsNavigation else { return }
        let appearance = sharedBarAppearance()
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.compactScrollEdgeAppearance = appearance
    }
    private func sharedBarAppearance() -> UINavigationBarAppearance {

        let appearance = UINavigationBarAppearance()
        if DerPlayGlassPalette.settingsNeedsOpaqueSurface {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .systemGroupedBackground
        } else {
            appearance.configureWithTransparentBackground()
        }
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        return appearance
    }
    private func applySharedAppearance(to page: UIViewController) {
        if usesEmbeddedSettings { page.overrideUserInterfaceStyle = .dark }
        page.view.backgroundColor = DerPlayGlassPalette.settingsSurface
        guard !DerPlayGlassPalette.nativeSettingsNavigation else { return }
        let appearance = sharedBarAppearance()
        page.navigationItem.standardAppearance = appearance
        page.navigationItem.scrollEdgeAppearance = appearance
        page.navigationItem.compactAppearance = appearance
        page.navigationItem.compactScrollEdgeAppearance = appearance
    }
    private var acceptsMenuBack: Bool {
        guard transitionCoordinator == nil, presentedViewController == nil,
              topViewController?.presentedViewController == nil else { return false }
        return !usesEmbeddedSettings || canRequestBack?() == true
    }
    @discardableResult
    func requestBackOrClose() -> Bool {
        guard usesEmbeddedSettings, acceptsMenuBack, let page = topViewController else { return false }
        let depth = viewControllers.count
        let generation = menuNavigationGeneration
        view.endEditing(true)
        // Editing callbacks may synchronously replace the visible settings page.
        guard acceptsMenuBack, topViewController === page,
              DerPlayMenuBackPolicy.sameOrigin(depth: depth, generation: generation,
                  currentDepth: viewControllers.count, currentGeneration: menuNavigationGeneration) else { return false }
        if depth > 1 {
            return popViewController(animated: true) != nil
        }
        guard depth == 1, let onClose else { return false }
        onClose()
        return true
    }
    // One recognizer on the shared outer layer owns all embedded edge returns.
    // Keep UIKit's ordinary push/pop animation, but do not let a second native
    // interactive recognizer change the stack during that same finger stroke.
    private func configureMenuBackGestures() {
        interactivePopGestureRecognizer?.delegate = self
        interactivePopGestureRecognizer?.isEnabled = !usesEmbeddedSettings && viewControllers.count > 1
        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *), usesEmbeddedSettings {
            interactiveContentPopGestureRecognizer?.delegate = self
            interactiveContentPopGestureRecognizer?.isEnabled = false
        }
        #endif
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !usesEmbeddedSettings, acceptsMenuBack else { return false }
        return gestureRecognizer === interactivePopGestureRecognizer && viewControllers.count > 1
    }
    // Capture the origin before movement, never re-interpret a child gesture as
    // a root close if another action changes the page or completes a transition.
    func makeEdgeBackAction() -> (() -> Bool)? {
        guard usesEmbeddedSettings, acceptsMenuBack, let page = topViewController else { return nil }
        let depth = viewControllers.count
        let generation = menuNavigationGeneration
        return { [weak self, weak page] in
            guard let self, let page, self.parent != nil, self.acceptsMenuBack,
                  self.topViewController === page,
                  DerPlayMenuBackPolicy.sameOrigin(depth: depth, generation: generation,
                      currentDepth: self.viewControllers.count, currentGeneration: self.menuNavigationGeneration) else { return false }
            return self.requestBackOrClose()
        }
    }
    @objc private func refreshNavigationMaterials() {
        if usesEmbeddedSettings { overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance }
        view.backgroundColor = DerPlayGlassPalette.settingsSurface
        configureLegacyBarAppearance()
        for page in viewControllers {
            if page.isViewLoaded { applySharedAppearance(to: page) }
            let items = (page.navigationItem.leftBarButtonItems ?? []) + (page.navigationItem.rightBarButtonItems ?? [])
            for item in items {
                guard let button = item.customView as? UIButton,
                      button.accessibilityIdentifier == "derplay.navigation.glass",
                      let image = button.configuration?.image else { continue }
                button.configuration = navigationGlassConfiguration(image: image)
                button.layer.shadowOpacity = DerPlayGlassPalette.usesNativeButtonGlass ? 0 : 0.12
                button.transform = .identity
            }
        }
    }
    private func navigationGlassConfiguration(image: UIImage?) -> UIButton.Configuration {
        let native = DerPlayGlassPalette.nativeButtonConfiguration()
        var configuration = native ?? UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.image = image
        configuration.baseForegroundColor = .label
        if native == nil {
            configuration.baseBackgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor(white: 0.28, alpha: 1) : UIColor(white: 0.98, alpha: 1)
            }
            configuration.background.strokeColor = UIColor { traits in
                UIColor.white.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.20 : 0.85)
            }
            configuration.background.strokeWidth = 0.8
        }
        return configuration
    }
    private func glassButton(symbol: String, label: String, action: @escaping () -> Void) -> UIBarButtonItem {
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        let primaryAction = UIAction { _ in
            DerPlayHaptics.lightImpact()
            action()
        }

        #if compiler(>=6.2)
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            // Let UIKit own navigation-bar glass and its transition snapshots.
            // Custom UIButton.Configuration.glass() views inside bar items can briefly
            // expose a square backing layer while a page is pushed or popped.
            let item = UIBarButtonItem(image: image, primaryAction: primaryAction)
            item.accessibilityLabel = label
            item.accessibilityIdentifier = "derplay.navigation.glass"
            item.tintColor = .label
            return item
        }
        #endif

        // Older systems retain the custom capsule, where UIKit has no native
        // navigation-bar glass treatment.
        let configuration = navigationGlassConfiguration(image: image)
        let button = UIButton(configuration: configuration, primaryAction: primaryAction)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = "derplay.navigation.glass"
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44)
        ])
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.12
        button.layer.shadowRadius = 3
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
        button.configurationUpdateHandler = { button in
            guard !UIAccessibility.isReduceMotionEnabled else { button.transform = .identity; return }
            UIView.animate(withDuration: 0.15) {
                button.transform = button.isHighlighted
                    ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            }
        }
        let item = UIBarButtonItem(customView: button)
        item.accessibilityLabel = label
        return item
    }
    private func installBack(on page: UIViewController) {
        guard page !== viewControllers.first, page.navigationItem.leftBarButtonItem == nil else { return }
        page.navigationItem.leftBarButtonItem = glassButton(symbol: "chevron.backward", label: "返回") { [weak self, weak page] in
            guard let self, let page, self.topViewController === page, self.viewControllers.count > 1 else { return }
            if self.usesEmbeddedSettings { _ = self.requestBackOrClose() }
            else { self.popViewController(animated: true) }
        }
    }
    // R204: settings are dismissed with the native sheet drag gesture.
    private func clearTrailingPlaybackControls(on page: UIViewController) {
        let items = (page.navigationItem.rightBarButtonItems ?? []).filter {
            $0.accessibilityIdentifier != "derplay.navigation.playback" && $0.accessibilityIdentifier != "derplay.close.settings" && $0.accessibilityIdentifier != "derplay.connection.slot"
        }
        page.navigationItem.rightBarButtonItems = items.isEmpty ? nil : items
    }

}

// Pure thresholds, measured in points in the shared layer coordinate space.
// A rightward swipe may start anywhere in the physical left half of the layer.
enum DerPlayMenuBackPolicy {
    static func startsAtEdge(_ x: CGFloat, bounds: CGRect, card: CGRect) -> Bool {
        guard x.isFinite, !bounds.isEmpty, !card.isEmpty, x >= bounds.minX else { return false }
        return x <= bounds.midX
    }
    static func sameOrigin(depth: Int, generation: Int, currentDepth: Int, currentGeneration: Int) -> Bool {
        depth > 0 && depth == currentDepth && generation == currentGeneration
    }
    static func begins(velocity: CGPoint) -> Bool {
        velocity.x > 0 && velocity.x > abs(velocity.y)
    }
    static func completes(translation: CGPoint, velocity: CGPoint) -> Bool {
        guard translation.x > abs(translation.y) else { return false }
        return translation.x >= 44 || (translation.x >= 18 && velocity.x >= 350 && begins(velocity: velocity))
    }
}

/// Transparent hit target covering only the exterior of the shared card.
/// In-card bottom controls must continue reaching their original sibling views.
final class DerPlayMenuExteriorControl: UIControl {
    var excludedCardFrame: CGRect = .zero
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && !excludedCardFrame.contains(point)
    }
}

/// Persistent L2 layer. The button and panel are siblings; neither is reparented.
final class ConnectionControlLayer: UIView, UIGestureRecognizerDelegate {
    let panel = UIView()
    let backdrop = DerPlayMenuExteriorControl()
    let grabber = UIView()
    private let button: UIButton
    private weak var homeSlot: UIView?
    private weak var homeCard: DerPlayHomeControlCard?
    private weak var homeRow: UIView?
    private weak var progressLine: UIView?
    private weak var homeInfo: UIView?
    private weak var homeInfoTap: UIView?
    private var animator: UIViewPropertyAnimator?
    private var generation = 0
    private var queuedOpen: Bool?
    private var menuMotionStarted: TimeInterval?
    private(set) var progress: CGFloat = 0
    private var dragStart: CGFloat = 0
    private var dragReturnOpen = false
    private weak var dragOwner: UIPanGestureRecognizer?
    private var dragging = false
    private var contentConstraints: [NSLayoutConstraint] = []
    private var keyboardLimit: NSLayoutConstraint?
    private var contentBottom: NSLayoutConstraint?
    private var motionContentHeight: NSLayoutConstraint?
    private var targetOpen = false
    var onClosed: (() -> Void)?
    var onBackRequest: (() -> Bool)?
    var onEdgeBackAction: (() -> (() -> Bool)?)?
    var onExteriorCloseRequest: (() -> Void)?
    var canDrag: (() -> Bool)?
    var isHomeLayoutAnimating: (() -> Bool)?
    // A single session uses a stable height. Content changes scroll inside it.
    private struct MotionGeometry {
        let bounds: CGRect
        let height: CGFloat
        let home: CGRect
        let card: CGRect
        let menuBottom: CGFloat
        static func expandedTop(bounds: CGRect, card: CGRect, safeTop: CGFloat) -> CGFloat {
            // Mirror the real outer bottom gap, not a fixed detent or safe-area constant.
            let bottomGap = max(0, bounds.maxY - card.maxY)
            return min(card.minY, bounds.minY + max(bottomGap, safeTop + 8))
        }
        func cardFrame(at progress: CGFloat) -> CGRect {
            let top = card.minY - height * min(1, max(0, progress))
            return CGRect(x: card.minX, y: top, width: card.width, height: card.maxY - top)
        }
        func dragProgress(from start: CGFloat, translation: CGFloat) -> CGFloat {
            min(1, max(0, start - translation / max(1, height)))
        }
        func releaseOpen(progress: CGFloat, velocity: CGFloat, cancelled: Bool, returnOpen: Bool) -> Bool {
            cancelled ? returnOpen : (progress - velocity * 0.18 / max(1, height) > 0.5)
        }

        func menuFrame(at progress: CGFloat) -> CGRect {
            // Match the actual card top at every point, not a second
            // interpolation from the progress line. Bottom remains fixed.
            let top = cardFrame(at: min(1, max(0, progress))).minY
            return CGRect(x: card.minX, y: top, width: card.width, height: max(0, menuBottom - top))
        }
    }
    private var motionGeometry: MotionGeometry?
    var active = false { didSet { if active != oldValue { updateButtonAppearance() } } }
    var refreshPending = false { didSet { if refreshPending != oldValue { updateButtonAppearance() } } }
    private var playbackSymbol: String { refreshPending ? "arrow.clockwise" : (active ? "stop.fill" : "play.fill") }

    private let playbackContent = UIView()
    private let playbackIcon = UIImageView()
    private var pendingLayout = false
    private var layoutReconciliationSuspended = false
    private var rootTransitionLayoutActive = false
    private lazy var headerPan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
    private lazy var menuBackEdge = UIPanGestureRecognizer(target: self, action: #selector(handleMenuBackEdge(_:)))
    private lazy var backdropTap = UITapGestureRecognizer(target: self, action: #selector(closeFromBackdrop(_:)))
    private var edgeBackAction: (() -> Bool)?

    init(button: UIButton, homeSlot: UIView, homeCard: DerPlayHomeControlCard, homeRow: UIView,
         progressLine: UIView, homeInfo: UIView, homeInfoTap: UIView) {
        self.button = button
        self.homeSlot = homeSlot
        self.homeCard = homeCard; self.homeRow = homeRow; self.progressLine = progressLine
        self.homeInfo = homeInfo; self.homeInfoTap = homeInfoTap
        super.init(frame: .zero)
        backgroundColor = .clear
        // Keep the hit-test surface active even at the first frame of expansion.
        backdrop.backgroundColor = .clear
        backdrop.isAccessibilityElement = false
        addSubview(backdrop)
        // A single pan covers the left half of the screen, including the inset card.
        // A recognized pan cancels the tap; an exterior touch-up is NOT a tap.
        menuBackEdge.delegate = self
        menuBackEdge.maximumNumberOfTouches = 1
        menuBackEdge.cancelsTouchesInView = true
        addGestureRecognizer(menuBackEdge)
        backdropTap.require(toFail: menuBackEdge)
        backdrop.addGestureRecognizer(backdropTap)
        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 32
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        addSubview(panel)
        grabber.backgroundColor = .tertiaryLabel
        grabber.layer.cornerRadius = 2
        grabber.isUserInteractionEnabled = false
        panel.addSubview(grabber)
        button.translatesAutoresizingMaskIntoConstraints = true
        addSubview(button)
        // Keep the native button as the only interactive material surface.
        playbackContent.isUserInteractionEnabled = false
        playbackContent.accessibilityElementsHidden = true
        playbackContent.clipsToBounds = true
        playbackIcon.contentMode = .scaleAspectFit
        playbackIcon.tintColor = .white
        playbackContent.addSubview(playbackIcon)
        button.addSubview(playbackContent)
        button.configuration?.imageColorTransformer = UIConfigurationColorTransformer { _ in .clear }
        button.configuration?.title = nil
        button.configurationUpdateHandler = { [weak self] button in
            guard let self else { return }
            let color = self.refreshPending ? DerPlayGlassPalette.refreshYellow : (self.active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen)
            if var configuration = button.configuration, configuration.baseBackgroundColor != color {
                configuration.baseBackgroundColor = color
                button.configuration = configuration
            }
            let alpha: CGFloat = button.isEnabled ? (button.isHighlighted ? 0.75 : 1) : 0.45
            self.playbackIcon.alpha = alpha
        }
        updateButtonAppearance()
        headerPan.delegate = self
        headerPan.cancelsTouchesInView = true
        panel.addGestureRecognizer(headerPan)
        panel.isHidden = true
        backdrop.isHidden = true
        button.accessibilityIdentifier = "derplay.connection.playback"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func refreshAppearance() {
        panel.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance
        homeCard?.refreshGlassStyle()
    }
    var acceptsPlaybackTap: Bool { !layoutReconciliationSuspended && animator == nil && !dragging }
    var isExpandedOrMoving: Bool { targetOpen || progress > 0 || animator != nil || dragging }
    var acceptsMenuBack: Bool {
        targetOpen && progress == 1 && acceptsPlaybackTap && canDrag?() != false
    }

    /// Freeze the manually positioned home button while UIKit rotates
    /// the owning root view. The button then participates in the same system
    /// coordinate transform instead of being independently remeasured.
    func setLayoutReconciliationSuspended(_ suspended: Bool) {
        guard layoutReconciliationSuspended != suspended else { return }
        layoutReconciliationSuspended = suspended
        guard !suspended else { edgeBackAction = nil; return }
        guard animator == nil, !dragging else {
            pendingLayout = true
            return
        }
        pendingLayout = false
        setNeedsLayout()
        layoutIfNeeded()
        reconcileSettledLayout()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !layoutReconciliationSuspended else { return }
        if isHomeLayoutAnimating?() == true { reconcileHomeLayoutAnimation() }
        else { reconcileSettledLayout() }
    }
    // Also called after the root controller lays out the sibling home slot.
    func reconcileSettledLayout() {
        guard !layoutReconciliationSuspended else { pendingLayout = true; return }
        if animator != nil || dragging { pendingLayout = true; return }
        UIView.performWithoutAnimation {
            render(progress)
        }
    }
    // The home card and its persistent primary control are siblings. When
    // the root layout transaction animates, join it instead of snapping the
    // control to its final slot with performWithoutAnimation.
    func reconcileHomeLayoutAnimation() {
        guard !layoutReconciliationSuspended, animator == nil, !dragging else {
            pendingLayout = true; return
        }
        render(progress)
    }
    // Reconcile the final home geometry while input is still suspended.
    // The receiver owns the surrounding non-animated layout transaction.
    func reconcileRootTransitionLayout() {
        guard animator == nil, !dragging else { pendingLayout = true; return }
        rootTransitionLayoutActive = true
        defer { rootTransitionLayoutActive = false }
        render(progress)
        pendingLayout = false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        return hit
    }
    func installContent(_ content: UIView) {
        panel.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance
        panel.insertSubview(content, belowSubview: grabber)
        content.translatesAutoresizingMaskIntoConstraints = false
        let bottom = content.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        bottom.priority = UILayoutPriority(998)
        contentBottom = bottom
        contentConstraints = [
            content.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            content.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 0), bottom
        ]
        NSLayoutConstraint.activate(contentConstraints)
        let fixedHeight = content.heightAnchor.constraint(equalToConstant: 0)
        motionContentHeight = fixedHeight
        // The keyboard can shrink the list, never change the shared motion geometry.
        // Activate only while settled open, so a panel below the screen is unconstrained.
        let limit = content.bottomAnchor.constraint(lessThanOrEqualTo: keyboardLayoutGuide.topAnchor)
        limit.priority = UILayoutPriority(999)
        keyboardLimit = limit
    }
    func uninstallContent(_ content: UIView) {
        edgeBackAction = nil
        keyboardLimit?.isActive = false
        keyboardLimit = nil
        motionContentHeight?.isActive = false
        motionContentHeight = nil
        contentBottom = nil
        NSLayoutConstraint.deactivate(contentConstraints)
        contentConstraints.removeAll()
        content.isHidden = true
        panel.isHidden = true
        grabber.isHidden = true
        content.removeFromSuperview()
    }
    private func freezeMenuContent(_ geometry: MotionGeometry) {
        keyboardLimit?.isActive = false
        contentBottom?.isActive = false
        motionContentHeight?.constant = max(0, geometry.menuFrame(at: 1).height - 16)
        motionContentHeight?.isActive = true
        panel.layoutIfNeeded()
    }
    private func thawMenuContent(open: Bool) {
        motionContentHeight?.isActive = false
        contentBottom?.isActive = true
        keyboardLimit?.isActive = open
        panel.layoutIfNeeded()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard acceptsMenuBack else { return false }
        return onBackRequest?() ?? false
    }
    private func updatePlaybackBacking() {
        button.layer.cornerRadius = button.bounds.height / 2
        button.layer.cornerCurve = .continuous
        // UIButton.Configuration owns the semantic glass capsule or solid fallback.
        button.backgroundColor = .clear
    }
    func updateButtonAppearance() {
        updatePlaybackBacking()
        button.setNeedsUpdateConfiguration()
        playbackIcon.image = UIImage(systemName: playbackSymbol,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold))
        button.accessibilityLabel = refreshPending ? CWL("刷新 CarPlay") : (active ? CWL("停止 CarPlay") : CWL("启动 CarPlay"))
        // Model progress is already the destination during a property animation.
        // Do not overwrite in-flight foreground geometry on a network state update.
        if animator == nil { layoutPlaybackContent() }
        else { pendingLayout = true }
    }
    private func layoutPlaybackContent() {
        playbackContent.frame = button.bounds
        let iconSize: CGFloat = 30
        playbackIcon.image = UIImage(systemName: playbackSymbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: iconSize, weight: .semibold))
        playbackIcon.frame = CGRect(x: (button.bounds.width - iconSize) / 2,
                                    y: (button.bounds.height - iconSize) / 2,
                                    width: iconSize, height: iconSize)
        playbackIcon.alpha = button.isEnabled ? (button.isHighlighted ? 0.75 : 1) : 0.45
    }
    private func captureGeometry() -> MotionGeometry? {
        guard let homeSlot, let homeRow, let progressLine, let window,
              homeSlot.window === window, homeSlot.bounds.width > 0, homeSlot.bounds.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let home = homeSlot.convert(homeSlot.bounds, to: self)
        let card = homeRow.convert(homeRow.bounds, to: self)
        let menuBottom = progressLine.convert(progressLine.bounds, to: self).minY - 8
        guard home.minX.isFinite, home.minY.isFinite, card.width > 0, card.height > 0,
              menuBottom > card.minY, bounds.insetBy(dx: -1, dy: -1).contains(home) else { return nil }
        let expandedTop = MotionGeometry.expandedTop(bounds: bounds, card: card, safeTop: safeAreaInsets.top)
        return MotionGeometry(bounds: bounds, height: max(0, card.minY - expandedTop),
                              home: home, card: card, menuBottom: menuBottom)
    }
    private func render(_ value: CGFloat) {
        progress = min(1, max(0, value))
        guard !layoutReconciliationSuspended || rootTransitionLayoutActive else { pendingLayout = true; return }
        guard let geometry = motionGeometry ?? captureGeometry() else { return }
        let frame = geometry.cardFrame(at: progress)
        // The material surface is the original home card, not a second sheet.
        if let homeCard, let parent = homeCard.superview {
            homeCard.setSurfaceFrame(convert(frame, to: parent))
        }
        // Cover all exterior space, including the side and bottom gaps,
        // but never consume touches inside the actual shared card.
        backdrop.frame = geometry.bounds
        backdrop.excludedCardFrame = frame.offsetBy(dx: -geometry.bounds.minX, dy: -geometry.bounds.minY)
        panel.frame = geometry.menuFrame(at: progress)
        // Keep native menu controls at full opacity throughout the reveal.
        panel.alpha = 1
        // During an interactive drag hide the entire menu before its header
        // overlaps the collapsed information slot. Restore on cancellation.
        if dragging { panel.isHidden = progress < 0.18 }
        grabber.frame = CGRect(x: (panel.bounds.width - 40) / 2, y: 6, width: 40, height: 4)
        homeInfo?.alpha = 1 - progress
        homeInfoTap?.isUserInteractionEnabled = progress == 0 && !targetOpen
        homeInfoTap?.accessibilityElementsHidden = progress > 0 || targetOpen
        // Playback is always the same slot, with the same icon and dimensions.
        button.frame = geometry.home
        updatePlaybackBacking()
        layoutPlaybackContent()
    }
    // Settled gestures update the real frames directly. Do not scrub a
    // UIKit animator across separate native glass and navigation layers.
    // A spring drives only the remaining distance after release.
    private func settle(_ open: Bool, materialAnimated: Bool) {
        animator = nil
        motionGeometry = nil
        targetOpen = open
        let destination: CGFloat = open ? 1 : 0
        UIView.performWithoutAnimation {
            render(destination)
            homeInfo?.alpha = open ? 0 : 1
            if materialAnimated { homeCard?.endMaterialTransition(expanded: open) }
            else { homeCard?.setSettingsExpanded(open) }
            panel.isHidden = !open
            grabber.isHidden = !open
            for child in panel.subviews where child !== grabber { child.isHidden = !open }
            backdrop.isHidden = !open
            if open { thawMenuContent(open: true) }
        }
        accessibilityViewIsModal = false
        homeInfoTap?.isUserInteractionEnabled = !open
        homeInfoTap?.accessibilityElementsHidden = open
        if pendingLayout { pendingLayout = false; setNeedsLayout() }
        if let started = menuMotionStarted {
            menuMotionStarted = nil
            LocalDiagnosticLog.append(String(format: "Glass menu motion settled open=%@ elapsedMs=%.1f", open ? "yes" : "no", (ProcessInfo.processInfo.systemUptime - started) * 1000))
        }
        // Preserve the attached navigation until the last requested endpoint.
        let requested = queuedOpen
        queuedOpen = nil
        if let requested, requested != open { setExpanded(requested); return }
        if !open { onClosed?() }
    }
    private func makeTransition(to destination: CGFloat) -> UIViewPropertyAnimator {
        menuMotionStarted = ProcessInfo.processInfo.systemUptime
        LocalDiagnosticLog.append("Glass menu motion begin targetOpen=\(destination == 1)")
        homeCard?.beginMaterialTransition()
        generation += 1
        let ticket = generation
        let spring = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.88) { [weak self] in
            guard let self else { return }
            self.render(destination)
            self.homeCard?.setSettingsExpanded(destination == 1)
            self.panel.layoutIfNeeded()
        }
        spring.isUserInteractionEnabled = true
        spring.addCompletion { [weak self] _ in
            guard let self, self.generation == ticket else { return }
            self.settle(destination == 1, materialAnimated: true)
        }
        animator = spring
        return spring
    }
    func setExpanded(_ open: Bool) {
        // Defer a new target instead of reversing an already committed native
        // effect animation or detaching the navigation mid-flight.
        if dragging || animator != nil { queuedOpen = open; return }
        targetOpen = open
        edgeBackAction = nil
        keyboardLimit?.isActive = false
        if !open { endEditing(true) }
        accessibilityViewIsModal = false
        UIView.performWithoutAnimation {
            motionGeometry = motionGeometry ?? captureGeometry()
            if let geometry = motionGeometry { freezeMenuContent(geometry) }
            render(progress)
        }
        guard let geometry = motionGeometry, geometry.height > 0 else {
            queuedOpen = nil
            settle(false, materialAnimated: false)
            setNeedsLayout()
            return
        }
        let destination: CGFloat = open ? 1 : 0
        homeInfoTap?.isUserInteractionEnabled = false
        // Never reveal the fixed-height navigation over the home information
        // during a closing spring. The same glass still animates to its endpoint.
        panel.isHidden = !open
        grabber.isHidden = !open
        for child in panel.subviews where child !== grabber { child.isHidden = !open }
        backdrop.isHidden = false
        if UIAccessibility.isReduceMotionEnabled || abs(progress-destination) < 0.001 {
            settle(open, materialAnimated: false)
            return
        }
        makeTransition(to: destination).startAnimation()
    }
    @objc private func closeFromBackdrop(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, acceptsMenuBack else { return }
        onExteriorCloseRequest?()
    }
    @objc private func handleMenuBackEdge(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .ended:
            // Consume once even when the destination has changed or is blocked.
            let action = edgeBackAction
            edgeBackAction = nil
            guard acceptsMenuBack,
                  DerPlayMenuBackPolicy.completes(translation: gesture.translation(in: self), velocity: gesture.velocity(in: self)) else { return }
            _ = action?()
        case .cancelled, .failed:
            edgeBackAction = nil
        default: break
        }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === menuBackEdge else { return true }
        edgeBackAction = nil
        guard acceptsMenuBack, let hit = touch.view,
              hit === backdrop || hit.isDescendant(of: backdrop) || hit === panel || hit.isDescendant(of: panel),
              DerPlayMenuBackPolicy.startsAtEdge(touch.location(in: self).x, bounds: bounds,
                  card: backdrop.convert(backdrop.excludedCardFrame, to: self)) else { return false }
        // Do not steal adjustment gestures from embedded sliders/text controls.
        var candidate: UIView? = hit
        while let item = candidate, item !== panel, item !== backdrop, item !== self {
            if item is UIControl || (item as? UITextView)?.isEditable == true { return false }
            candidate = item.superview
        }
        edgeBackAction = onEdgeBackAction?()
        return edgeBackAction != nil
    }
    // Let vertical scrolling and row swipes proceed when the edge pan rejects
    // their direction, but do not let a competing scroll pan consume a valid back.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === menuBackEdge && otherGestureRecognizer is UIPanGestureRecognizer &&
            otherGestureRecognizer.view?.isDescendant(of: panel) == true
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === menuBackEdge {
            return acceptsMenuBack && edgeBackAction != nil && DerPlayMenuBackPolicy.begins(velocity: menuBackEdge.velocity(in: self))
        }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, canDrag?() != false, !dragging else { return false }
        let velocity = pan.velocity(in: self)
        guard abs(velocity.y) > abs(velocity.x) else { return false }
        // Only start a new drag from a settled open card. Native scroll
        // gestures remain independent; no paused spring can own the frames.
        return targetOpen && progress == 1 && animator == nil && velocity.y > 0 && pan.location(in: panel).y <= 64
    }
    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard !dragging, animator == nil, targetOpen, progress == 1,
                  let geometry = captureGeometry(), geometry.height > 0 else { return }
            motionGeometry = geometry
            dragReturnOpen = targetOpen
            endEditing(true)
            accessibilityViewIsModal = false
            dragOwner = gesture
            dragging = true
            UIView.performWithoutAnimation { freezeMenuContent(geometry); render(progress) }
            dragStart = progress
            gesture.setTranslation(.zero, in: self)
        case .changed:
            guard dragging, dragOwner === gesture, let geometry = motionGeometry else { return }
            let next = geometry.dragProgress(from: dragStart, translation: gesture.translation(in: self).y)
            UIView.performWithoutAnimation { render(next) }
        case .ended, .cancelled, .failed:
            guard dragging, dragOwner === gesture else { return }
            dragOwner = nil
            dragging = false
            let velocity = gesture.velocity(in: self).y
            let open = queuedOpen ?? motionGeometry?.releaseOpen(progress: progress, velocity: velocity, cancelled: gesture.state != .ended, returnOpen: dragReturnOpen) ?? dragReturnOpen
            queuedOpen = nil
            setExpanded(open)
        default: break
        }
    }
}

final class DerPlayPreviewMark: UIView {
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isAccessibilityElement = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func draw(_ rect: CGRect) {
        let scale = min(bounds.width, bounds.height) / 80
        guard let c = UIGraphicsGetCurrentContext() else { return }
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x: (bounds.width - 80 * scale) / 2, y: (bounds.height - 80 * scale) / 2)
        c.scaleBy(x: scale, y: scale)
        let ink = UIColor(white: 0.60, alpha: 1)
        ink.setStroke(); ink.setFill()
        let ring = UIBezierPath(arcCenter: CGPoint(x: 40, y: 40), radius: 27, startAngle: .pi / 4, endAngle: 7 * .pi / 4, clockwise: true)
        ring.lineWidth = 8; ring.lineCapStyle = .round; ring.stroke()
        let triangle = UIBezierPath(); triangle.move(to: CGPoint(x: 32, y: 22)); triangle.addLine(to: CGPoint(x: 62, y: 40)); triangle.addLine(to: CGPoint(x: 32, y: 58)); triangle.close(); triangle.fill()
    }
}

/// User-approved Dashboard illustration, not a captured CarPlay frame or device status.
/// Day and night artwork is separate; Dock placement is composed locally.
struct DerPlayAppearancePreview: View {
    let night: Bool
    var dock: DerPlayDockPosition = .automatic
    private let apps = ["DerPlayDashboardMaps", "DerPlayDashboardMusic", "DerPlayDashboardMessages"]
    private var ink: Color { night ? .white : Color(red: 0.12, green: 0.16, blue: 0.20) }
    private var dockTint: Color { night ? Color(red: 0.07, green: 0.10, blue: 0.15) : Color(red: 0.87, green: 0.91, blue: 0.95) }
    private var clock: some View {
        Text("9:41").font(.system(size: 9, weight: .semibold)).monospacedDigit()
    }
    private var launcher: some View {
        Image(systemName: "square.grid.3x3.fill").font(.system(size: 10))
    }
    private func dockItems(iconSize: CGFloat, horizontal: Bool = false) -> some View {
        Group {
            if horizontal { launcher } else { clock }
            Spacer(minLength: 2)
            ForEach(apps, id: \.self) { asset in
                Image(night ? asset + "Night" : asset).resizable().scaledToFit().frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                Spacer(minLength: 2)
            }
            if horizontal { clock } else { launcher }
        }
    }
    private func dashboard(width: CGFloat, height: CGFloat) -> some View {
        // This is an illustration, not the live video surface. Fit all artwork
        // into the reserved area without cropping map labels or widget content.
        Image(night ? "DerPlayDashboardNight" : "DerPlayDashboardDay")
            .resizable()
            .frame(width: width, height: height)
            .clipped()
    }
    private func sideBar(width: CGFloat, height: CGFloat) -> some View {
        let iconSize = min(18, max(10, (height - 32) / 3))
        return VStack(spacing: 0) { dockItems(iconSize: iconSize) }
            .padding(.vertical, 3).frame(width: width, height: height)
            .background(dockTint)
    }
    var body: some View {
        GeometryReader { g in
            let width = max(0, g.size.width)
            let height = max(0, g.size.height)
            if dock == .bottom {
                let barHeight = min(height * 0.23, min(22, max(16, width * 0.06)))
                VStack(spacing: 0) {
                    dashboard(width: width, height: height - barHeight)
                    HStack(spacing: 4) {
                        dockItems(iconSize: max(0, min(16, barHeight - 4)), horizontal: true)
                    }
                    .padding(.horizontal, 10).frame(width: width, height: barHeight)
                    .background(dockTint)
                }
            } else {
                let barWidth = min(width * 0.15, 30)
                HStack(spacing: 0) {
                    if !dock.driverSide(legacy: false) { sideBar(width: barWidth, height: height) }
                    dashboard(width: width - barWidth, height: height)
                    if dock.driverSide(legacy: false) { sideBar(width: barWidth, height: height) }
                }
            }
        }
        .foregroundStyle(ink)
        .background(dockTint)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ink.opacity(0.10), lineWidth: 1))
        .accessibilityLabel("CarPlay \(night ? "夜间" : "日间")外观，Dock \(dock.title)示意")
        .accessibilityElement(children: .ignore)
    }
}
