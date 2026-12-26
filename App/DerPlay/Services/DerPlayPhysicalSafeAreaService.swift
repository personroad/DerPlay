// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

/// Capture only a settled, real fullscreen iPhone window. The original R518
/// geometry model is reused; only a validated measurement is cached, never guessed from a
/// device model or a rotated portrait view. Changes apply on the next startup.
@MainActor final class DerPlayPhysicalSafeAreaService {
    private static let measurementKey = "derplay.localPhysicalSafeArea.measurement.v1"
    private weak var measuredScene: UIWindowScene?
    private var loadedSignature: LocalPhoneGeometryEvidence.ScreenSignature?
    private var evidence: LocalPhoneGeometryEvidence?
    private var lastCaptureAttempt: TimeInterval = -.infinity

    // R518 begin/check/finish/scheduleLocalCalibrationResumeIfNeeded, extracted
    // to the existing service. Build25 remains owner of the receiver start.
    private var localCalibrationController: NativeVideoFullscreenController?
    private var localCalibrationID: UUID?
    private var localCalibrationPresented = false
    private var localCalibrationMayResume = false
    private var localCalibrationAttemptedSignature: LocalPhoneGeometryEvidence.ScreenSignature?
    private var localCalibrationResumeID: UUID?
    private var localCalibrationPortraitRequestID: UUID?
    private weak var calibrationOwner: UIViewController?
    private weak var calibrationScene: UIWindowScene?
    private var calibrationOrientation: UIInterfaceOrientationMask = .portrait
    private var calibrationPlan: (width: Int, height: Int)?
    private var resumeStart: (() -> Void)?
    private var calibrationLog: ((String) -> Void)?
    private var localCalibrationResumeDeadline: TimeInterval = 0
    private var localCalibrationResumeScheduledID: UUID?
    var isCalibrating: Bool { localCalibrationID != nil || localCalibrationResumeID != nil }

    // Screen signature is available as soon as the real app window is attached.
    // It does not depend on a landscape safe-area measurement.
    func prepareLocalDisplayGeometry(for scene: UIWindowScene) {
        _ = measurement(for: scene)
    }

    @discardableResult
    func beginLocalCalibrationIfNeeded(from owner: UIViewController,
                                       width: Int, height: Int,
                                       log: @escaping (String) -> Void,
                                       resume: @escaping () -> Void) -> Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone, !isCalibrating,
              let scene = owner.viewIfLoaded?.window?.windowScene,
              scene.activationState == .foregroundActive else { return false }
        let signature = self.signature(scene)
        prepareLocalDisplayGeometry(for: scene)
        guard FullscreenSafeAreaGeometry.matchesCanvasAspect(
                CGSize(width: signature.logicalLongSide, height: signature.logicalShortSide), width: width, height: height),
              declaration(scene: scene, localOnly: true, viewAreaIsFull: true, width: width, height: height) == nil,
              localCalibrationAttemptedSignature != signature else { return false }
        guard owner.presentedViewController == nil, owner.navigationController?.presentedViewController == nil,
              owner.transitionCoordinator == nil, !owner.isBeingDismissed else { return false }
        let id = UUID()
        let controller = NativeVideoFullscreenController(orientationMask: .landscape)
        localCalibrationID = id
        localCalibrationController = controller
        localCalibrationAttemptedSignature = signature
        localCalibrationMayResume = true
        localCalibrationPresented = false
        calibrationOwner = owner
        calibrationScene = scene
        calibrationOrientation = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation) ?? .portrait
        calibrationPlan = (width, height)
        resumeStart = resume
        calibrationLog = log
        log("R518 preconnection native landscape safe-area measurement started")
        let container = controller.view!
        container.backgroundColor = .systemBackground
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.startAnimating()
        indicator.accessibilityLabel = CWL("请稍候")
        container.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.centerXAnchor.constraint(equalTo: container.safeAreaLayoutGuide.centerXAnchor),
            indicator.centerYAnchor.constraint(equalTo: container.safeAreaLayoutGuide.centerYAnchor)
        ])
        let recheck: () -> Void = { [weak self, weak controller] in
            DispatchQueue.main.async {
                guard let self, let controller else { return }
                self.checkLocalCalibration(id, controller: controller)
            }
        }
        controller.layoutChanged = recheck
        controller.geometryTransitionChanged = recheck
        owner.setNeedsUpdateOfSupportedInterfaceOrientations()
        owner.navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // This controller is a short-lived measurement surface. Avoid an extra
        // fade animation during first launch, which appears as a flash before
        // the actual CarPlay session starts.
        owner.present(controller, animated: false) { [weak self, weak controller] in
            guard let self, let controller, self.localCalibrationID == id,
                  self.localCalibrationController === controller else { return }
            self.localCalibrationPresented = true
            guard let actualScene = controller.viewIfLoaded?.window?.windowScene,
                  actualScene === self.calibrationScene, self.localCalibrationMayResume else {
                self.finishLocalCalibration(id, controller: controller, measured: false); return
            }
            if !actualScene.interfaceOrientation.isLandscape, actualScene.activationState == .foregroundActive {
                DerPlayFullscreenCoordinator.requestOrientation(.landscape, on: controller) { _ in }
            }
            recheck()
            // R518 bounded fallback after UIKit finishes presenting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak controller] in
                guard let self, let controller, self.localCalibrationID == id,
                      self.localCalibrationController === controller else { return }
                self.finishLocalCalibration(id, controller: controller, measured: false)
            }
        }
        // R518: only release a rejected presentation after there is no relationship or transition.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak controller] in
            guard let self, let controller, self.localCalibrationID == id,
                  self.localCalibrationController === controller, !self.localCalibrationPresented,
                  controller.presentingViewController == nil, !controller.isBeingPresented else { return }
            self.finishLocalCalibration(id, controller: controller, measured: false)
        }
        return true
        #endif
    }

    private func checkLocalCalibration(_ id: UUID, controller: NativeVideoFullscreenController) {
        guard localCalibrationID == id, localCalibrationController === controller,
              localCalibrationPresented, localCalibrationMayResume,
              !controller.geometryTransitioning, controller.transitionCoordinator == nil,
              let scene = controller.viewIfLoaded?.window?.windowScene,
              scene === calibrationScene, scene.activationState == .foregroundActive,
              let container = controller.viewIfLoaded, let plan = calibrationPlan else { return }
        capture(owner: controller, container: container, acceptUnchanged: true)
        guard declaration(scene: scene, localOnly: true, viewAreaIsFull: true,
                          width: plan.width, height: plan.height) != nil else { return }
        finishLocalCalibration(id, controller: controller, measured: true)
    }

    private func finishLocalCalibration(_ id: UUID, controller: NativeVideoFullscreenController, measured: Bool) {
        guard localCalibrationID == id, localCalibrationController === controller else { return }
        calibrationLog?("R518 preconnection native landscape safe-area measurement=\(measured ? "verified" : "unavailable"); returning to home before connection")
        localCalibrationPresented = false
        localCalibrationController = nil
        controller.layoutChanged = nil
        controller.geometryTransitionChanged = nil
        calibrationOwner?.setNeedsUpdateOfSupportedInterfaceOrientations()
        calibrationOwner?.navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let settled: () -> Void = { [weak self] in
            guard let self, self.localCalibrationID == id else { return }
            self.localCalibrationID = nil
            guard self.localCalibrationMayResume else { self.resumeStart = nil; return }
            self.localCalibrationMayResume = false
            self.localCalibrationResumeID = id
            self.localCalibrationPortraitRequestID = nil
            self.localCalibrationResumeDeadline = ProcessInfo.processInfo.systemUptime + 8
            self.scheduleLocalCalibrationResumeIfNeeded()
        }
        if controller.presentingViewController != nil {
            controller.dismiss(animated: false, completion: settled)
        } else { settled() }
    }

    func scheduleLocalCalibrationResumeIfNeeded() {
        guard let id = localCalibrationResumeID, localCalibrationResumeScheduledID != id else { return }
        localCalibrationResumeScheduledID = id
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.localCalibrationResumeScheduledID == id { self.localCalibrationResumeScheduledID = nil }
            guard self.localCalibrationResumeID == id else { return }
            guard ProcessInfo.processInfo.systemUptime < self.localCalibrationResumeDeadline else {
                self.retryLocalCalibrationResume(id)
                return
            }
            guard let owner = self.calibrationOwner, let scene = owner.viewIfLoaded?.window?.windowScene,
                  scene === self.calibrationScene else {
                self.retryLocalCalibrationResume(id)
                return
            }
            guard scene.activationState == .foregroundActive,
                  owner.transitionCoordinator == nil, owner.presentedViewController == nil,
                  owner.navigationController?.presentedViewController == nil else {
                self.retryLocalCalibrationResume(id)
                return
            }
            // R518 waits for the actual home geometry; Build25 also permits a landscape home.
            if let current = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation),
               !self.calibrationOrientation.contains(current) {
                if self.localCalibrationPortraitRequestID != id {
                    self.localCalibrationPortraitRequestID = id
                    DerPlayFullscreenCoordinator.requestOrientation(self.calibrationOrientation, on: owner) { _ in }
                }
                self.retryLocalCalibrationResume(id)
                return
            }
            guard let current = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation),
                  self.calibrationOrientation.contains(current),
                  scene.interfaceOrientation.isLandscape == (owner.view.bounds.width > owner.view.bounds.height) else {
                self.retryLocalCalibrationResume(id)
                return
            }
            self.localCalibrationResumeID = nil
            self.localCalibrationPortraitRequestID = nil
            self.localCalibrationResumeDeadline = 0
            self.calibrationLog?("R518 preconnection home restored; resuming explicit connection request")
            let resume = self.resumeStart
            self.resumeStart = nil
            resume?()
        }
    }

    private func retryLocalCalibrationResume(_ id: UUID) {
        guard localCalibrationResumeID == id else { return }
        guard ProcessInfo.processInfo.systemUptime < localCalibrationResumeDeadline else {
            localCalibrationResumeID = nil
            localCalibrationPortraitRequestID = nil
            localCalibrationResumeDeadline = 0
            localCalibrationResumeScheduledID = nil
            resumeStart = nil
            calibrationLog?("R518 preconnection home geometry not settled; explicit start required")
            return
        }
        guard localCalibrationResumeScheduledID != id else { return }
        localCalibrationResumeScheduledID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if self.localCalibrationResumeScheduledID == id { self.localCalibrationResumeScheduledID = nil }
            guard self.localCalibrationResumeID == id else { return }
            self.scheduleLocalCalibrationResumeIfNeeded()
        }
    }

    func cancelCalibration() {
        // R518 stop invalidates the pending start. A background event cannot restart it.
        if isCalibrating {
            localCalibrationAttemptedSignature = nil
            calibrationLog?("R518 pending local start cancelled")
        }
        localCalibrationMayResume = false
        localCalibrationResumeID = nil
        localCalibrationPortraitRequestID = nil
        localCalibrationResumeDeadline = 0
        localCalibrationResumeScheduledID = nil
        resumeStart = nil
        if localCalibrationPresented, let id = localCalibrationID, let controller = localCalibrationController {
            finishLocalCalibration(id, controller: controller, measured: false)
        }
    }

    private func signature(_ scene: UIWindowScene) -> LocalPhoneGeometryEvidence.ScreenSignature {
        let screen = scene.screen, logical = screen.bounds.size, native = screen.nativeBounds.size
        return .init(logicalShortSide: Double(min(logical.width, logical.height)),
                     logicalLongSide: Double(max(logical.width, logical.height)),
                     nativeShortSide: Double(min(native.width, native.height)),
                     nativeLongSide: Double(max(native.width, native.height)),
                     scale: Double(screen.scale), nativeScale: Double(screen.nativeScale),
                     systemVersion: UIDevice.current.systemVersion)
    }

    // Adapt R518's screen-signature cache. Revalidate when a scene or display
    // changes; the cached sample does not certify the current live viewport.
    private func measurement(for scene: UIWindowScene) -> LocalPhoneGeometryEvidence? {
        let current = signature(scene)
        if measuredScene !== scene || loadedSignature != current {
            measuredScene = scene
            loadedSignature = current
            let data = UserDefaults.standard.data(forKey: Self.measurementKey)
            evidence = DerPlayPhysicalSafeAreaPolicy.restoredMeasurement(data, signature: current)
            if data != nil && evidence == nil {
                UserDefaults.standard.removeObject(forKey: Self.measurementKey)
            }
        }
        return evidence
    }

    @discardableResult
    func capture(owner: UIViewController, container: UIView, acceptUnchanged: Bool = false) -> Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone,
              !owner.isBeingDismissed, !owner.isBeingPresented, owner.transitionCoordinator == nil,
              let window = container.window, let scene = window.windowScene,
              scene.activationState == .foregroundActive, scene.interfaceOrientation.isLandscape,
              scene.statusBarManager?.isStatusBarHidden == true,
              container.bounds.origin == .zero, container.bounds.width > container.bounds.height,
              FullscreenSafeAreaGeometry.matchesFullWindowDestination(container.bounds,
                  window: window.bounds, scene: scene.coordinateSpace.bounds),
              abs(container.convert(container.bounds, to: window).minX - window.bounds.minX) <= 0.5,
              abs(container.convert(container.bounds, to: window).minY - window.bounds.minY) <= 0.5 else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCaptureAttempt >= 0.5 else { return false }
        lastCaptureAttempt = now
        let bounds = container.bounds, safe = container.safeAreaInsets
        guard let plan = FullscreenSafeAreaGeometry.plan(bounds: bounds,
              safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
              orientation: .landscape) else { return false }
        let current = signature(scene)
        let sample = LocalPhoneGeometryEvidence(signature: current,
            width: Double(plan.contentRect.width), height: Double(plan.contentRect.height),
            containerWidth: Double(bounds.width), containerHeight: Double(bounds.height),
            measuredInsets: .init(top: Double(safe.top), left: Double(safe.left),
                                  bottom: Double(safe.bottom), right: Double(safe.right)),
            measurementDirection: scene.interfaceOrientation.rawValue)
        guard let data = DerPlayPhysicalSafeAreaPolicy.encodedMeasurement(sample) else { return false }
        guard measurement(for: scene) != sample else { return acceptUnchanged }
        measuredScene = scene
        loadedSignature = current
        evidence = sample
        UserDefaults.standard.set(data, forKey: Self.measurementKey)
        return true
        #endif
    }

    func canvasRatio(scene: UIWindowScene?, localOnly: Bool, viewAreaIsFull: Bool) -> (width: Int, height: Int)? {
        guard localOnly, viewAreaIsFull, let scene,
              scene.activationState == .foregroundActive else { return nil }
        // R518 localPhoneAutoRatio: never substitute measured content ratio.
        return signature(scene).landscapeCanvasRatio
    }

    func declaration(scene: UIWindowScene?, localOnly: Bool, viewAreaIsFull: Bool,
                     width: Int, height: Int) -> LocalProtocolSafeArea? {
        guard localOnly, viewAreaIsFull, let scene,
              scene.activationState == .foregroundActive, let evidence = measurement(for: scene) else { return nil }
        return DerPlayPhysicalSafeAreaPolicy.declaration(enabled: true, localOnly: localOnly,
            viewAreaIsFull: viewAreaIsFull, evidence: evidence, signature: signature(scene), width: width, height: height)
    }
}
