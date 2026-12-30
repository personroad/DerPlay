import UIKit
import SwiftUI

/// The arranged row can lay out independently of the root controller (UIStackView).
final class PreviewGeometryAnchor: UIView {
    var onGeometryChanged: (() -> Void)?
    private var lastFrame: CGRect?
    private var lastBounds: CGRect?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard lastFrame != frame || lastBounds != bounds else { return }
        lastFrame = frame
        lastBounds = bounds
        onGeometryChanged?()
    }
}

/// Root-level video host. Empty space never intercepts the home dashboard.
/// The preview clip applies to both visual pixels and UIKit hit testing.
final class PersistentVideoHost: UIView {
    // A rectangular UIKit view mask can participate in the same system
    // animation as its sibling scroll viewport. No separately timed CA path.
    private let previewMask = UIView()
    private var viewport: CGRect?
    private var maskBounds: CGRect?

    func setPreviewViewport(_ rect: CGRect?, alongsideRootTransition: Bool = false) {
        guard viewport != rect || (rect != nil && maskBounds != bounds) else { return }
        viewport = rect
        maskBounds = rect == nil ? nil : bounds
        let apply = {
            if let rect {
                self.previewMask.backgroundColor = .black
                self.previewMask.frame = rect
                if self.mask !== self.previewMask { self.mask = self.previewMask }
            } else {
                self.mask = nil
            }
        }
        if alongsideRootTransition { apply() }
        else { UIView.performWithoutAnimation(apply) }
    }

    func visibleRect(of child: UIView) -> CGRect? {
        let rect = child.convert(child.bounds, to: self).intersection(viewport ?? bounds)
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let viewport, !viewport.contains(point) { return nil }
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        return hit
    }
}

// Home-only layout policy. Inputs are safe-area geometry and natural content
// measurements, never the last compressed viewport (which would cause feedback).
struct DerPlayHomeElasticLayout: Equatable {
    let ratio: CGFloat
    let rotated = false
    let rowAspect: CGFloat
    let rowWidth: CGFloat
    let split: Bool
    let titleSize: CGFloat
    let titleTop: CGFloat
    let informationHeight: CGFloat
    let cardBottom: CGFloat

    var titleHeight: CGFloat { titleSize + 8 }

    static func resolve(aspect: CGFloat, columnWidth: CGFloat, safeWidth: CGFloat,
                        safeHeight: CGFloat, cardHeight: CGFloat, naturalInformation: CGFloat,
                        minimumInformation: CGFloat, vehicleHeight: CGFloat) -> Self {
        let a = aspect.isFinite && aspect > 0 ? max(0.001, min(1000, aspect)) : 1
        func positive(_ x: CGFloat) -> CGFloat { x.isFinite ? max(0, x) : 0 }
        let w = positive(columnWidth), h = positive(safeHeight)
        let floor = max(44, positive(minimumInformation))
        var info = max(floor, 96, positive(naturalInformation))
        var title: CGFloat = 32, top: CGFloat = 24, bottom: CGFloat = 48
        let fixed = positive(cardHeight) + positive(vehicleHeight) + 36 + 8
        // Try the full-width preview first. Spend slack on the preferred
        // header, information and raised card; compress them before the video.
        var deficit = max(0, fixed + title + top + info + bottom + w * a - h)
        func reclaim(_ value: inout CGFloat, minimum: CGFloat) {
            let amount = min(deficit, max(0, value - minimum))
            value -= amount; deficit -= amount
        }
        reclaim(&top, minimum: 8)
        reclaim(&title, minimum: 20)
        reclaim(&info, minimum: floor)
        reclaim(&bottom, minimum: 12)
        // Avoid subpixel churn when UIKit reports a slightly different fit.
        title = title.rounded(.down); top = top.rounded(.down)
        info = max(floor, info.rounded(.down)); bottom = bottom.rounded(.down)
        let viewport = max(0, h - positive(cardHeight) - bottom - top - title - 8)
        let budget = max(0, viewport - info - positive(vehicleHeight) - 36)
        // Side-by-side is reserved for genuinely wide device viewports, not
        // merely a tall CarPlay source. A narrow portrait phone stays vertical.
        let split = a > 1 && positive(safeWidth) > h * 1.2 && w >= 400 && w * a > budget
        let cap = split ? max(0, (w - 12) / 2) : w
        let videoBudget = split ? max(0, viewport - positive(vehicleHeight) - 24) : budget
        // The scroll fallback retains a usable preview on very short screens.
        let fitted = min(cap, max(min(cap, split ? 80 : 120), videoBudget / a))
        return Self(ratio: 1/a, rowAspect: a, rowWidth: fitted, split: split,
                    titleSize: title, titleTop: top, informationHeight: info, cardBottom: bottom)
    }
}

// Hosts the unchanged R518 views. Session actions and settings ownership stay
// in the upstream controller; this class owns only UI composition/lifecycle.
@MainActor final class DerPlayShellCoordinator {
    private let dashboardState = DerPlayGlassDashboardState()
    private var homePreviewMaximumRadius: CGFloat = 22
    private var model = DerPlayHomeViewModel()
    let vehicleCard = DerPlayVehicleInformationCard(frame: .zero)
    private var dashboardHost: HomeDashboardHostingController?
    private var dashboardStatusRefreshPending = false
    private var browserCopyFeedbackGeneration = UUID()
    private var backdropController: UIHostingController<DerPlayGlassBackdrop>?
    private let idlePreview = UIView()
    private let idlePreviewArtwork = UIImageView()
    private let idlePreviewDim = UIView()
    private let idlePreviewMark = DerPlayPreviewMark(frame: .zero)
    private let idlePreviewMessage = UILabel()
    let inlineVideoShadow = PreviewGeometryAnchor()
    let homePreviewShadowSurface = UIView()
    let persistentVideoHost = PersistentVideoHost()
    private var homeLayoutAnimator: UIViewPropertyAnimator?
    private var homePreviewAnimationID: UUID?
    private var homeLayoutTransactionActive = false
    var isAnimatingHomePreview: Bool { homePreviewAnimationID != nil }
    // The natural measurement is independent of the compressed viewport.
    var dashboardNaturalHeight: CGFloat { max(96, dashboardHost?.naturalHeight ?? 96) }
    private weak var homeTitle: UILabel?
    private var titleOpacity: CGFloat = 0.72

    func setDashboardLayoutHeight(_ height: CGFloat) {
        dashboardHost?.setLayoutHeight(height)
        if abs(dashboardState.informationHeight - height) > 0.5 { dashboardState.informationHeight = height }
    }
    func finishDashboardHeightAnimation() { dashboardHost?.finishHeightAnimation() }
    func setDashboardRootTransitionActive(_ active: Bool) { dashboardHost?.setRootTransitionActive(active) }

    // R518 configureDerPlayPreview: retain its mark, text and centered content.
    // R518: one permanent arranged row owns the placeholder and live host geometry.
    func installHomePreview(in container: UIView, cornerRadius: CGFloat) {
        idlePreviewMark.translatesAutoresizingMaskIntoConstraints = false
        let iconWidth = idlePreviewMark.widthAnchor.constraint(equalToConstant: 64)
        let iconHeight = idlePreviewMark.heightAnchor.constraint(equalToConstant: 64)
        iconWidth.priority = .defaultHigh; iconHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([iconWidth, iconHeight])
        idlePreviewMessage.text = CWL("正在启动 CarPlay")
        idlePreviewMessage.textColor = .lightGray
        idlePreviewMessage.textAlignment = .center
        idlePreviewMessage.font = .preferredFont(forTextStyle: .headline)
        idlePreviewMessage.adjustsFontForContentSizeCategory = true
        idlePreviewMessage.numberOfLines = 0
        let content = UIStackView(arrangedSubviews: [idlePreviewMark, idlePreviewMessage])
        content.axis = .vertical; content.alignment = .center; content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        idlePreviewArtwork.translatesAutoresizingMaskIntoConstraints = false
        idlePreviewArtwork.contentMode = .scaleAspectFill
        idlePreviewArtwork.clipsToBounds = true
        idlePreviewArtwork.isHidden = true
        idlePreviewDim.translatesAutoresizingMaskIntoConstraints = false
        idlePreviewDim.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        idlePreviewDim.isHidden = true
        idlePreview.backgroundColor = .black
        homePreviewMaximumRadius = cornerRadius
        idlePreview.layer.cornerRadius = cornerRadius
        idlePreview.layer.cornerCurve = .circular
        idlePreview.clipsToBounds = true
        idlePreview.addSubview(idlePreviewArtwork)
        idlePreview.addSubview(idlePreviewDim)
        idlePreview.addSubview(content)
        // The stack may temporarily collapse a hidden arranged view to zero.
        // Let its internal content constraints yield to that collapse.
        let contentHeight = content.heightAnchor.constraint(lessThanOrEqualTo: idlePreview.heightAnchor)
        contentHeight.priority = .defaultHigh
        let contentWidth = content.widthAnchor.constraint(lessThanOrEqualTo: idlePreview.widthAnchor, constant: -24)
        contentWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            idlePreviewArtwork.leadingAnchor.constraint(equalTo: idlePreview.leadingAnchor),
            idlePreviewArtwork.trailingAnchor.constraint(equalTo: idlePreview.trailingAnchor),
            idlePreviewArtwork.topAnchor.constraint(equalTo: idlePreview.topAnchor),
            idlePreviewArtwork.bottomAnchor.constraint(equalTo: idlePreview.bottomAnchor),
            idlePreviewDim.leadingAnchor.constraint(equalTo: idlePreview.leadingAnchor),
            idlePreviewDim.trailingAnchor.constraint(equalTo: idlePreview.trailingAnchor),
            idlePreviewDim.topAnchor.constraint(equalTo: idlePreview.topAnchor),
            idlePreviewDim.bottomAnchor.constraint(equalTo: idlePreview.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: idlePreview.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: idlePreview.centerYAnchor),
            contentWidth, contentHeight
        ])
        idlePreview.translatesAutoresizingMaskIntoConstraints = false
        idlePreview.isUserInteractionEnabled = false
        inlineVideoShadow.backgroundColor = .clear
        inlineVideoShadow.layer.cornerRadius = cornerRadius
        inlineVideoShadow.layer.cornerCurve = .circular
        homePreviewShadowSurface.isUserInteractionEnabled = false
        homePreviewShadowSurface.accessibilityElementsHidden = true
        homePreviewShadowSurface.backgroundColor = .clear
        homePreviewShadowSurface.isHidden = true
        DerPlayGlassPalette.previewShadow(homePreviewShadowSurface)
        inlineVideoShadow.addSubview(idlePreview)
        NSLayoutConstraint.activate([
            idlePreview.leadingAnchor.constraint(equalTo: inlineVideoShadow.leadingAnchor),
            idlePreview.trailingAnchor.constraint(equalTo: inlineVideoShadow.trailingAnchor),
            idlePreview.topAnchor.constraint(equalTo: inlineVideoShadow.topAnchor),
            idlePreview.bottomAnchor.constraint(equalTo: inlineVideoShadow.bottomAnchor)
        ])
        container.translatesAutoresizingMaskIntoConstraints = true
        persistentVideoHost.addSubview(container)
    }

    func setHomeSplitPresentation(_ split: Bool) {
        if dashboardState.splitPreview != split { dashboardState.splitPreview = split }
    }

    // R518 layout transaction, adapted to the existing shell owner and fullscreen ownership.
    // Commit the constraint change and sibling geometry inside the same animation.
    func performHomeLayoutMutation(on owner: UIViewController, animated: Bool,
                                   layout: @escaping () -> Void, interaction: @escaping () -> Void,
                                   _ mutation: @escaping () -> Void) {
        if homeLayoutTransactionActive { mutation(); return }
        if homeLayoutAnimator == nil {
            homeLayoutTransactionActive = true
            owner.view.layoutIfNeeded()
            homeLayoutTransactionActive = false
        }
        let applyLayout = { [weak self, weak owner] in
            guard let self, let owner else { return }
            self.homeLayoutTransactionActive = true
            defer { self.homeLayoutTransactionActive = false }
            mutation()
            self.dashboardHost?.view.layoutIfNeeded()
            owner.view.layoutIfNeeded()
            layout()
        }
        if let animator = homeLayoutAnimator, animated, animator.state == .active, animator.isRunning {
            animator.addAnimations(applyLayout)
            return
        }
        finishHomeLayoutForSystemTransition(on: owner, layout: layout, interaction: interaction)
        guard animated else { applyLayout(); interaction(); return }
        let animationID = UUID()
        homePreviewAnimationID = animationID
        interaction()
        let animator = UIViewPropertyAnimator(duration: 0.38, curve: .easeInOut, animations: applyLayout)
        homeLayoutAnimator = animator
        animator.addCompletion { [weak self] _ in
            guard let self, self.homePreviewAnimationID == animationID else { return }
            self.homeLayoutTransactionActive = false
            self.homeLayoutAnimator = nil
            self.homePreviewAnimationID = nil
            layout()
            interaction()
        }
        animator.startAnimation()
    }

    func finishHomeLayoutForSystemTransition(on owner: UIViewController, layout: () -> Void, interaction: () -> Void) {
        guard let animator = homeLayoutAnimator else { return }
        homeLayoutAnimator = nil
        homePreviewAnimationID = nil
        if animator.state == .active { animator.stopAnimation(true) }
        homeLayoutTransactionActive = false
        UIView.performWithoutAnimation { owner.view.layoutIfNeeded(); layout() }
        interaction()
    }

    // A local design radius in points: no source-raster or protocol dependency.
    // Keep the short-edge proportion on small/landscape/portrait preview cards.
    static func previewCornerRadius(cardSize: CGSize, maximumRadius: CGFloat) -> CGFloat {
        let width = cardSize.width, height = cardSize.height
        guard width.isFinite, height.isFinite, maximumRadius.isFinite,
              width > 0, height > 0, maximumRadius > 0 else { return 0 }
        return min(maximumRadius, min(width, height) * 0.07)
    }

    // The same circular radius is used for the video mask and the outer shadow.
    // Both use the same policy on their respective presentation bounds; during
    // row resize a transient aspect-fit viewport can be smaller than the row.
    @discardableResult
    func updatePreviewCornerRadius(cardSize: CGSize) -> CGFloat {
        let radius = Self.previewCornerRadius(cardSize: cardSize, maximumRadius: homePreviewMaximumRadius)
        let rowRadius = Self.previewCornerRadius(cardSize: inlineVideoShadow.bounds.size,
                                                 maximumRadius: homePreviewMaximumRadius)
        if idlePreview.layer.cornerRadius != rowRadius { idlePreview.layer.cornerRadius = rowRadius }
        if inlineVideoShadow.layer.cornerRadius != rowRadius { inlineVideoShadow.layer.cornerRadius = rowRadius }

        return radius
    }

    func updateHomePreviewShadow(target: CGRect, viewport: CGRect) {
        let surface = homePreviewShadowSurface
        guard !target.isEmpty, target.minX.isFinite, target.minY.isFinite,
              target.width.isFinite, target.height.isFinite else { surface.isHidden = true; return }
        let visible = target.intersection(viewport)
        // The scroll view clips content, not this shadow. Fade the single shadow
        // out as its card leaves the viewport; do not introduce a rectangular clip.
        let fraction = visible.isNull ? 0 : min(1, visible.width * visible.height / (target.width * target.height))
        surface.isHidden = fraction <= 0
        surface.alpha = max(0, min(1, (fraction - 0.92) / 0.08))
        surface.frame = target
        let radius = Self.previewCornerRadius(cardSize: target.size, maximumRadius: homePreviewMaximumRadius)
        surface.layer.shadowPath = UIBezierPath(roundedRect: surface.bounds, cornerRadius: radius).cgPath
    }

    func setLivePreviewVisible(_ visible: Bool) {
        idlePreview.isHidden = visible
        inlineVideoShadow.backgroundColor = .clear
        inlineVideoShadow.layer.cornerCurve = .circular
        if !visible { updatePreviewCornerRadius(cardSize: inlineVideoShadow.bounds.size) }
    }

    func installBackdrop(on owner: UIViewController, in homeContainer: UIView) {
        let backdrop = UIHostingController(rootView: DerPlayGlassBackdrop(state: dashboardState, onTitleOpacity: { [weak self] opacity in
            guard let self else { return }
            self.titleOpacity = opacity
            self.homeTitle?.alpha = opacity
        }))
        backdropController = backdrop
        owner.addChild(backdrop)
        backdrop.view.backgroundColor = .clear
        backdrop.view.isUserInteractionEnabled = false
        backdrop.view.accessibilityElementsHidden = true
        backdrop.view.translatesAutoresizingMaskIntoConstraints = false
        homeContainer.addSubview(backdrop.view)
        NSLayoutConstraint.activate([
            backdrop.view.leadingAnchor.constraint(equalTo: homeContainer.leadingAnchor),
            backdrop.view.trailingAnchor.constraint(equalTo: homeContainer.trailingAnchor),
            backdrop.view.topAnchor.constraint(equalTo: homeContainer.topAnchor),
            backdrop.view.bottomAnchor.constraint(equalTo: homeContainer.bottomAnchor)
        ])
        backdrop.didMove(toParent: owner)
    }

    // R518 title appearance (the home stack owns its geometry).
    func makeHomeTitle() -> UILabel {
        let derPlayTitle = UILabel()
        derPlayTitle.text = "DerPlay"
        // Georgia is supplied by iOS; no bundled font or custom text raster.
        derPlayTitle.font = UIFont(name: "Georgia-BoldItalic", size: 32)
            ?? UIFont.systemFont(ofSize: 32, weight: .bold)
        derPlayTitle.textColor = .white
        derPlayTitle.alpha = titleOpacity
        homeTitle = derPlayTitle
        derPlayTitle.adjustsFontSizeToFitWidth = true
        derPlayTitle.minimumScaleFactor = 0.625
        derPlayTitle.lineBreakMode = .byTruncatingTail
        derPlayTitle.numberOfLines = 1
        DerPlayGlassPalette.shadow(derPlayTitle, radius: 6, offset: 3)
        derPlayTitle.layer.shadowOpacity = 0.05
        derPlayTitle.textAlignment = .center; derPlayTitle.accessibilityTraits = .header
        return derPlayTitle
    }

    // The original R518 dashboard publishes its status region atomically.
    // Read the latest labels on the next turn, not the first notification's value.
    func scheduleDashboardStatus(readContent: @escaping () -> ([String?], String?, Bool, Bool)) {
        guard !dashboardStatusRefreshPending else { return }
        dashboardStatusRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dashboardStatusRefreshPending = false
            let (lines, address, needsCertificate, showsIdleLyrics) = readContent()
            var content = self.dashboardState.content
            content.statusLines = self.model.statusLines(lines)
            content.needsCertificate = needsCertificate
            content.showsIdleLyrics = showsIdleLyrics
            if content.browserCopyAddress != address {
                self.browserCopyFeedbackGeneration = UUID()
                content.browserAddressCopied = false
                content.browserCopyAddress = address
            }
            content.browserCopyAddressLabel = address.map { CWL("访问地址：{1}", [$0]) }
            guard content != self.dashboardState.content else { return }
            // Publish the status atomically without a second SwiftUI layout
            // animation. The measured row height drives the single viewport.
            self.dashboardState.content = content
        }
    }

    func copyBrowserAccessAddress(_ address: String) {
        guard dashboardState.browserCopyAddress == address else { return }
        UIPasteboard.general.string = address
        DerPlayHaptics.lightImpact()
        dashboardState.browserAddressCopied = true
        UIAccessibility.post(notification: .announcement, argument: CWL("访问地址已复制"))
        let generation = UUID()
        browserCopyFeedbackGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.browserCopyFeedbackGeneration == generation else { return }
            self.dashboardState.browserAddressCopied = false
        }
    }

    func makeDashboard(on owner: UIViewController, canAnimate: @escaping () -> Bool, actions: DerPlayHomeActions) -> UIHostingController<DerPlayGlassDashboard> {
        let host = HomeDashboardHostingController(rootView: DerPlayGlassDashboard(state: dashboardState,
            importCertificate: actions.importCertificate,
            copyBrowserAddress: actions.copyBrowserAddress,
            onMeasured: { [weak self] in self?.dashboardHost?.receiveMeasurement($0) }))
        dashboardHost = host
        owner.addChild(host)
        host.canAnimate = canAnimate
        // The UIKit home column already owns safe-area/scroll geometry.
        // Do not let hosting safe areas change the measured card viewport.
        if #available(iOS 16.4, macCatalyst 16.4, *) { host.safeAreaRegions = [] }
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = []
        host.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.installHeightConstraint()
        return host
    }

    func updateConnectionProfileTitle(_ name: String?, matched: Bool) {
        let title = name ?? "DerPlay"
        if homeTitle?.text != title { homeTitle?.text = title }
        if dashboardState.profileMatched != matched { dashboardState.profileMatched = matched }
    }

    func makeHomeSettingsButton(on owner: UIViewController, isConnection: Bool,
                                action: @escaping () -> Void) -> UIHostingController<DerPlayHomeSettingsDock> {
        let host = UIHostingController(rootView: DerPlayHomeSettingsDock(state: dashboardState,
            isConnection: isConnection, action: action))
        owner.addChild(host)
        if #available(iOS 16.4, macCatalyst 16.4, *) { host.safeAreaRegions = [] }
        host.overrideUserInterfaceStyle = .dark
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = []
        return host
    }

    func updateVehicleCard(_ presentation: DerPlayVehiclePresentation?) {
        vehicleCard.isHidden = presentation == nil
        vehicleCard.update(profileName: presentation?.profileName, pairedName: presentation?.pairedName,
                           sessionTitle: presentation?.sessionTitleKey.map { CWL($0) })
    }

    func updateOutputTitle(_ title: String) {
        if dashboardState.mode != title { dashboardState.mode = title }
    }

    func updateBackdrop(image: UIImage?, colors: [UIColor]) {
        let next = DerPlayGlassDashboardState.Backdrop(image: image, colors: colors)
        // The dedicated backdrop compositor owns animation; never animate the
        // dashboard or preview geometry along with a cover change.
        dashboardState.backdrop = next
    }

    func updateIdlePreviewArtwork(_ image: UIImage?) {
        idlePreviewArtwork.image = image
        let hasArtwork = image != nil
        idlePreviewArtwork.isHidden = !hasArtwork
        idlePreviewMark.isHidden = hasArtwork
        idlePreviewMessage.textColor = hasArtwork ? .white.withAlphaComponent(0.92) : .lightGray
        idlePreviewMessage.numberOfLines = hasArtwork ? 2 : 0
        refreshIdleArtworkVisibility()
    }

    private func refreshIdleArtworkVisibility() {
        let hasArtwork = idlePreviewArtwork.image != nil
        // A user photo is a clean artwork surface at every preview size,
        // including startup. The existing status region reports connection.
        idlePreviewDim.isHidden = true
        idlePreviewMessage.isHidden = hasArtwork
    }

    func setPlaybackActionTitle(_ title: String, button: UIButton) {
        model.playbackActionTitle = title
        button.accessibilityLabel = title
    }

    func refreshPlayback(button: UIButton, layer: ConnectionControlLayer?, running: Bool, waitingForNetwork: Bool, refreshPending: Bool = false) {
        idlePreviewMessage.text = CWL(model.idlePreviewMessageKey(running: running, waitingForNetwork: waitingForNetwork))
        refreshIdleArtworkVisibility()
        guard button.configuration != nil else { return }
        let active = model.playbackIsActive(running: running, waitingForNetwork: waitingForNetwork)
        let color = refreshPending ? DerPlayGlassPalette.refreshBlue : (active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen)
        button.configuration?.baseBackgroundColor = color
        // Tint the existing configuration without replacing the native material
        // or painting an opaque rectangular UIView background.
        button.tintColor = color
        layer?.active = active
        layer?.refreshPending = refreshPending
        if refreshPending { button.accessibilityLabel = CWL("刷新 CarPlay") }
        else if !model.playbackActionTitle.isEmpty { button.accessibilityLabel = model.playbackActionTitle }
    }

    func installConnectionLayer(in homeContainer: UIView, button: UIButton, homeSlot: UIView) -> ConnectionControlLayer {
        let connectionLayer = ConnectionControlLayer(button: button, homeSlot: homeSlot)
        connectionLayer.translatesAutoresizingMaskIntoConstraints = false
        homeContainer.addSubview(connectionLayer)
        NSLayoutConstraint.activate([
            connectionLayer.topAnchor.constraint(equalTo: homeContainer.topAnchor),
            connectionLayer.bottomAnchor.constraint(equalTo: homeContainer.bottomAnchor),
            connectionLayer.leadingAnchor.constraint(equalTo: homeContainer.leadingAnchor),
            connectionLayer.trailingAnchor.constraint(equalTo: homeContainer.trailingAnchor)
        ])
        return connectionLayer
    }

    func makeSettingsSheet(root: UIViewController) -> DerPlayGlassNavigationController {
        let navigation = DerPlayGlassNavigationController(rootViewController: root)
        navigation.navigationBar.prefersLargeTitles = false
        navigation.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.custom(identifier: .init("derplay-floating")) { [weak navigation] context in
                navigation?.resolvedHeight(maximum: context.maximumDetentValue) ?? context.maximumDetentValue * 0.86
            }, .large()]
            sheet.prefersGrabberVisible = true
            // Leave the native iOS 26 sheet corners to UIKit.
            if !DerPlayGlassPalette.nativeSettingsNavigation { sheet.preferredCornerRadius = 34 }
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        return navigation
    }

    func embedConnectionSettings(root: UIViewController, on owner: UIViewController, layer: ConnectionControlLayer,
                                 onClose: @escaping () -> Void) -> DerPlayGlassNavigationController {
        let navigation = DerPlayGlassNavigationController(rootViewController: root)
        navigation.reservesConnectionPlayback = true
        navigation.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        root.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in onClose() })
        owner.addChild(navigation)
        // The persistent R518 panel is a custom child container, not a modal
        // presentation. Forward appearance when mounting into the visible home.
        navigation.beginAppearanceTransition(true, animated: false)
        layer.installContent(navigation.view)
        layer.playbackSlot = { [weak navigation] in navigation?.playbackSlot }
        navigation.onPlaybackSlotChanged = { [weak layer] in layer?.setNeedsLayout() }
        navigation.didMove(toParent: owner)
        navigation.endAppearanceTransition()
        return navigation
    }

    func detachConnectionSettings(_ navigation: UINavigationController, layer: ConnectionControlLayer?) {
        navigation.view.endEditing(true)
        navigation.willMove(toParent: nil)
        // Let the visible SettingsPageController run its existing onLeave
        // (e.g. saving a Wi-Fi preset) before the navigation session is removed.
        navigation.beginAppearanceTransition(false, animated: false)
        (navigation as? DerPlayGlassNavigationController)?.onPlaybackSlotChanged = nil
        layer?.playbackSlot = nil
        layer?.uninstallContent(navigation.view)
        navigation.endAppearanceTransition()
        navigation.removeFromParent()
    }
}

// UIKit owns the visible height through the same elastic layout transaction
// as the preview/title/card. SwiftUI reports the natural rows, even when its
// viewport scrolls. No second height animator can fight the root geometry.
@MainActor private final class HomeDashboardHostingController: UIHostingController<DerPlayGlassDashboard> {
    var canAnimate: () -> Bool = { false }
    private(set) var naturalHeight: CGFloat = 96
    private var heightConstraint: NSLayoutConstraint?
    private var pendingMeasurement: DerPlayDashboardMeasurement?
    private var measurementScheduled = false
    private var rootTransitionActive = false

    func installHeightConstraint() {
        let constraint = view.heightAnchor.constraint(equalToConstant: 96)
        constraint.isActive = true
        heightConstraint = constraint
    }

    func setLayoutHeight(_ height: CGFloat) {
        guard height.isFinite, height > 0, let constraint = heightConstraint,
              abs(constraint.constant - height) > 0.5 else { return }
        constraint.constant = height
    }

    func receiveMeasurement(_ measurement: DerPlayDashboardMeasurement) {
        pendingMeasurement = measurement
        guard !rootTransitionActive, !measurementScheduled else { return }
        measurementScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measurementScheduled = false
            guard !self.rootTransitionActive, let measurement = self.pendingMeasurement else { return }
            self.pendingMeasurement = nil
            self.applyMeasurement(measurement)
        }
    }

    func setRootTransitionActive(_ active: Bool) {
        guard rootTransitionActive != active else { return }
        rootTransitionActive = active
        if !active, let measurement = pendingMeasurement {
            pendingMeasurement = nil
            applyMeasurement(measurement)
        }
    }

    private func applyMeasurement(_ measurement: DerPlayDashboardMeasurement) {
        guard measurement.rowsSize.height.isFinite, measurement.rowsSize.height > 0,
              measurement.rowsSize.width.isFinite, measurement.rowsSize.width > 0,
              abs(measurement.rowsSize.width - view.bounds.width) <= 1 else { return }
        let scale = max(1, view.traitCollection.displayScale)
        let height = ceil(measurement.rowsSize.height * scale) / scale
        guard abs(height - naturalHeight) > 0.5 else { return }
        naturalHeight = height
        parent?.view.setNeedsLayout()
    }

    // Kept as a lifecycle boundary for the existing fullscreen/root handoff.
    // There is no independent dashboard height animation to finish now.
    func finishHeightAnimation() {}
}
