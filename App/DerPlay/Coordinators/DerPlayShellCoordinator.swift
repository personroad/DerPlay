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
    private var backdropController: UIHostingController<DerPlayGlassBackdrop>?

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
    func scheduleDashboardStatus(readLines: @escaping () -> [String?]) {
        guard !dashboardStatusRefreshPending else { return }
        dashboardStatusRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dashboardStatusRefreshPending = false
            var content = self.dashboardState.content
            content.statusLines = self.model.statusLines(readLines())
            guard content != self.dashboardState.content else { return }
            self.dashboardState.content = content
            self.dashboardHost?.view.invalidateIntrinsicContentSize()
            self.dashboardHost?.view.setNeedsLayout()
        }
    }

    func makeDashboard(on owner: UIViewController, actions: DerPlayHomeActions) -> UIHostingController<DerPlayGlassDashboard> {
        let host = UIHostingController(rootView: DerPlayGlassDashboard(state: dashboardState,
            settings: { DerPlayHaptics.lightImpact(); actions.settings() },
            connection: { DerPlayHaptics.lightImpact(); actions.connection() },
            importCertificate: actions.importCertificate,
            copyBrowserAddress: actions.copyBrowserAddress,
            airPlayPicker: actions.airPlayPicker))
        dashboardHost = host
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

    func makeSettingsSheet(root: UIViewController, onDone: @escaping () -> Void) -> DerPlayGlassNavigationController {
        let navigation = DerPlayGlassNavigationController(rootViewController: root)
        navigation.navigationBar.prefersLargeTitles = false
        root.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in onDone() })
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
