import UIKit

// MARK: - R518 native fullscreen controller

final class NativeVideoFullscreenController: UIViewController {
    let orientationMask: UIInterfaceOrientationMask
    var entryWillAppear: ((UIViewControllerTransitionCoordinator?) -> Void)?
    var systemDismissalWillBegin: ((UIViewControllerTransitionCoordinator) -> Void)?
    var systemDismissalDidSettle: ((Bool) -> Void)?
    var layoutChanged: (() -> Void)?
    var geometryTransitionChanged: (() -> Void)?
    private(set) var geometryTransitioning = false
    private var geometryTransitionID: UUID?
    init(orientationMask: UIInterfaceOrientationMask) {
        self.orientationMask = orientationMask
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        modalPresentationCapturesStatusBarAppearance = true
        isModalInPresentation = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // One-shot registration prevents repeated geometry callbacks from
        // relocating the renderer again during the same presentation.
        let callback = entryWillAppear
        entryWillAppear = nil
        callback?(transitionCoordinator)
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed, let coordinator = transitionCoordinator,
              coordinator.viewController(forKey: .from) === self else { return }
        systemDismissalWillBegin?(coordinator)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard systemDismissalDidSettle != nil else { return }
        // Defer until UIKit has updated the presentation relationship.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentingViewController == nil,
                  self.viewIfLoaded?.window == nil, !self.isBeingDismissed, !self.isBeingPresented else { return }
            let callback = self.systemDismissalDidSettle
            // Successful cleanup consumes the hook. The home controller may
            // still need to reconcile a deferred detachment.
            self.systemDismissalDidSettle = nil
            callback?(false)
        }
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { orientationMask }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        if orientationMask == .portrait { return .portrait }
        if let current = presentingViewController?.viewIfLoaded?.window?.windowScene?.interfaceOrientation,
           current.isLandscape { return current }
        // Prefer the device's current landscape side when known, otherwise UIKit's
        // standard landscape-right starting orientation. Both sides remain supported.
        switch UIDevice.current.orientation {
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return .landscapeRight
        }
    }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        layoutChanged?()
        // A cancelled UIKit dismissal restores the visible controller.
        let callback = systemDismissalDidSettle
        systemDismissalDidSettle = nil
        callback?(true)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutChanged?()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutChanged?()
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let id = UUID()
        geometryTransitionID = id
        geometryTransitioning = true
        geometryTransitionChanged?()
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.layoutChanged?()
            self?.view.layoutIfNeeded()
        }, completion: { [weak self] _ in
            self?.finishGeometryTransition(id)
        })
        if !registered { finishGeometryTransition(id) }
    }
    private func finishGeometryTransition(_ id: UUID) {
        guard geometryTransitionID == id else { return }
        geometryTransitionID = nil
        geometryTransitioning = false
        layoutChanged?()
        geometryTransitionChanged?()
    }
}
