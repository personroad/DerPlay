import UIKit
import SwiftUI

// Hosts the unchanged R518 views. Session actions and settings ownership stay
// in the upstream controller; this class owns only UI composition/lifecycle.
@MainActor final class DerPlayShellCoordinator {
    private let dashboardState = DerPlayGlassDashboardState()
    private var model = DerPlayHomeViewModel()
    let vehicleCard = DerPlayVehicleInformationCard(frame: .zero)
    private var dashboardHost: UIHostingController<DerPlayGlassDashboard>?
    private var dashboardStatusRefreshPending = false
    private var browserCopyFeedbackGeneration = UUID()
    private var backdropController: UIHostingController<DerPlayGlassBackdrop>?
    private let idlePreview = UIView()
    private let idlePreviewMessage = UILabel()
    private var idlePreviewHeight: NSLayoutConstraint?

    // R518 configureDerPlayPreview: retain its mark, text and centered content.
    // Use a separate arranged view so the upstream Surface remains hidden until
    // the first decoded frame and retains its existing PiP/fullscreen lifecycle.
    func makeIdlePreview(aspectHeight: CGFloat, cornerRadius: CGFloat) -> UIView {
        let image = DerPlayPreviewMark(frame: .zero)
        image.translatesAutoresizingMaskIntoConstraints = false
        let iconWidth = image.widthAnchor.constraint(equalToConstant: 64)
        let iconHeight = image.heightAnchor.constraint(equalToConstant: 64)
        iconWidth.priority = .defaultHigh; iconHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([iconWidth, iconHeight])
        idlePreviewMessage.text = CWL("等待启动 CarPlay")
        idlePreviewMessage.textColor = .lightGray
        idlePreviewMessage.textAlignment = .center
        idlePreviewMessage.font = .preferredFont(forTextStyle: .headline)
        idlePreviewMessage.adjustsFontForContentSizeCategory = true
        idlePreviewMessage.numberOfLines = 0
        let content = UIStackView(arrangedSubviews: [image, idlePreviewMessage])
        content.axis = .vertical; content.alignment = .center; content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        idlePreview.backgroundColor = .black
        idlePreview.layer.cornerRadius = cornerRadius
        idlePreview.layer.cornerCurve = .continuous
        idlePreview.clipsToBounds = true
        idlePreview.addSubview(content)
        // The stack may temporarily collapse a hidden arranged view to zero.
        // Let its internal content constraints yield to that collapse.
        let contentHeight = content.heightAnchor.constraint(lessThanOrEqualTo: idlePreview.heightAnchor)
        contentHeight.priority = .defaultHigh
        let contentWidth = content.widthAnchor.constraint(lessThanOrEqualTo: idlePreview.widthAnchor, constant: -24)
        contentWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: idlePreview.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: idlePreview.centerYAnchor),
            contentWidth, contentHeight
        ])
        updateIdlePreviewAspect(aspectHeight)
        return idlePreview
    }

    func updateIdlePreviewAspect(_ ratio: CGFloat) {
        guard ratio.isFinite, ratio > 0,
              idlePreviewHeight.map({ abs($0.multiplier - ratio) > 0.000001 }) ?? true else { return }
        idlePreviewHeight?.isActive = false
        let constraint = idlePreview.heightAnchor.constraint(equalTo: idlePreview.widthAnchor, multiplier: ratio)
        // Visible preview follows the declared ratio before its mark/label intrinsic sizes.
        // Still yield to the required zero height of a hidden arranged subview.
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        idlePreviewHeight = constraint
    }

    func setLivePreviewVisible(_ visible: Bool) {
        idlePreview.isHidden = visible
    }

    func installBackdrop(on owner: UIViewController) {
        let backdrop = UIHostingController(rootView: DerPlayGlassBackdrop())
        backdropController = backdrop
        owner.addChild(backdrop)
        backdrop.view.backgroundColor = .clear
        backdrop.view.isUserInteractionEnabled = false
        backdrop.view.accessibilityElementsHidden = true
        backdrop.view.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(backdrop.view)
        NSLayoutConstraint.activate([
            backdrop.view.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            backdrop.view.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor),
            backdrop.view.topAnchor.constraint(equalTo: owner.view.topAnchor),
            backdrop.view.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor)
        ])
        backdrop.didMove(toParent: owner)
    }

    // R518 title appearance (the home stack owns its geometry).
    func makeHomeTitle() -> UILabel {
        let derPlayTitle = UILabel()
        derPlayTitle.text = "DerPlay"
        derPlayTitle.font = UIFont.systemFont(ofSize: 36, weight: .bold)
        derPlayTitle.textColor = DerPlayGlassPalette.accent
        derPlayTitle.adjustsFontSizeToFitWidth = true
        derPlayTitle.minimumScaleFactor = 0.75
        DerPlayGlassPalette.shadow(derPlayTitle, radius: 6, offset: 3)
        derPlayTitle.layer.shadowOpacity = 0.16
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
            let (lines, address, showsAirPlay, airPlayReady) = readContent()
            var content = self.dashboardState.content
            content.statusLines = self.model.statusLines(lines)
            if content.browserCopyAddress != address {
                self.browserCopyFeedbackGeneration = UUID()
                content.browserAddressCopied = false
                content.browserCopyAddress = address
            }
            content.browserCopyAddressLabel = address.map { CWL("访问地址：{1}", [$0]) }
            content.showsAirPlayPicker = showsAirPlay
            content.airPlayPickerReady = airPlayReady
            guard content != self.dashboardState.content else { return }
            // Original R518 atomic publication, respecting Reduce Motion.
            var transaction = Transaction(animation: UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 0.38))
            transaction.disablesAnimations = UIAccessibility.isReduceMotionEnabled
            withTransaction(transaction) { self.dashboardState.content = content }
            self.dashboardHost?.view.invalidateIntrinsicContentSize()
            self.dashboardHost?.view.setNeedsLayout()
        }
    }

    func copyBrowserAccessAddress(_ address: String) {
        guard dashboardState.browserCopyAddress == address else { return }
        UIPasteboard.general.string = address
        DerPlayHaptics.lightImpact()
        dashboardState.browserAddressCopied = true
        dashboardHost?.view.invalidateIntrinsicContentSize()
        UIAccessibility.post(notification: .announcement, argument: CWL("访问地址已复制"))
        let generation = UUID()
        browserCopyFeedbackGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.browserCopyFeedbackGeneration == generation else { return }
            self.dashboardState.browserAddressCopied = false
            self.dashboardHost?.view.invalidateIntrinsicContentSize()
        }
    }

    func updateHomeColumnWidth(_ width: CGFloat) {
        guard width.isFinite, width > 0, dashboardState.layoutWidth != width else { return }
        dashboardState.layoutWidth = width
        dashboardHost?.view.invalidateIntrinsicContentSize()
    }

    func makeDashboard(on owner: UIViewController, actions: DerPlayHomeActions) -> UIHostingController<DerPlayGlassDashboard> {
        let host = HomeDashboardHostingController(rootView: DerPlayGlassDashboard(state: dashboardState,
            settings: { DerPlayHaptics.lightImpact(); actions.settings() },
            connection: { DerPlayHaptics.lightImpact(); actions.connection() },
            importCertificate: actions.importCertificate,
            copyBrowserAddress: actions.copyBrowserAddress,
            airPlayPicker: actions.airPlayPicker))
        dashboardHost = host
        host.onSizeChanged = { [weak owner] in owner?.view.setNeedsLayout() }
        owner.addChild(host)
        host.view.backgroundColor = .clear
        host.sizingOptions = [.intrinsicContentSize]
        host.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.view.setContentCompressionResistancePriority(.required, for: .vertical)
        host.view.setContentHuggingPriority(.required, for: .vertical)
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

    func setPlaybackActionTitle(_ title: String, button: UIButton) {
        model.playbackActionTitle = title
        button.accessibilityLabel = title
    }

    func refreshPlayback(button: UIButton, layer: ConnectionControlLayer?, running: Bool, waitingForNetwork: Bool) {
        idlePreviewMessage.text = CWL(model.idlePreviewMessageKey(running: running, waitingForNetwork: waitingForNetwork))
        guard button.configuration != nil else { return }
        let active = model.playbackIsActive(running: running, waitingForNetwork: waitingForNetwork)
        let color = active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen
        button.configuration?.baseBackgroundColor = color
        button.tintColor = color
        layer?.active = active
        if !model.playbackActionTitle.isEmpty { button.accessibilityLabel = model.playbackActionTitle }
    }

    func installConnectionLayer(on owner: UIViewController, button: UIButton, homeSlot: UIView) -> ConnectionControlLayer {
        let connectionLayer = ConnectionControlLayer(button: button, homeSlot: homeSlot)
        connectionLayer.translatesAutoresizingMaskIntoConstraints = false
        owner.view.addSubview(connectionLayer)
        NSLayoutConstraint.activate([
            connectionLayer.topAnchor.constraint(equalTo: owner.view.topAnchor),
            connectionLayer.bottomAnchor.constraint(equalTo: owner.view.bottomAnchor),
            connectionLayer.leadingAnchor.constraint(equalTo: owner.view.leadingAnchor),
            connectionLayer.trailingAnchor.constraint(equalTo: owner.view.trailingAnchor)
        ])
        return connectionLayer
    }

    func makeSettingsSheet(root: UIViewController, onDone: @escaping (DerPlayGlassNavigationController) -> Void) -> DerPlayGlassNavigationController {
        let navigation = DerPlayGlassNavigationController(rootViewController: root)
        navigation.navigationBar.prefersLargeTitles = false
        root.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak navigation] _ in
            guard let navigation else { return }
            onDone(navigation)
        })
        navigation.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.custom(identifier: .init("derplay-floating")) { [weak navigation] context in
                navigation?.resolvedHeight(maximum: context.maximumDetentValue) ?? context.maximumDetentValue * 0.86
            }]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 34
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

private final class HomeDashboardHostingController: UIHostingController<DerPlayGlassDashboard> {
    var onSizeChanged: (() -> Void)?
    private var lastSize: CGSize?
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard lastSize != view.bounds.size else { return }
        lastSize = view.bounds.size
        onSizeChanged?()
    }
}
