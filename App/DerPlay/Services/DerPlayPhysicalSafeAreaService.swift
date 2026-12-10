// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

/// Capture only a settled, real fullscreen iPhone window. The original R518
/// geometry model is reused; only a validated measurement is cached, never guessed from a
/// device model or a rotated portrait view. Changes apply on the next startup.
@MainActor final class DerPlayPhysicalSafeAreaService {
    private static let preferenceKey = "derplay.localPhysicalSafeArea.enabled"
    private static let measurementKey = "derplay.localPhysicalSafeArea.measurement.v1"
    private weak var measuredScene: UIWindowScene?
    private var loadedSignature: LocalPhoneGeometryEvidence.ScreenSignature?
    private var evidence: LocalPhoneGeometryEvidence?
    private var lastCaptureAttempt: TimeInterval = -.infinity
    // Explicit, stopped-session calibration using R518's real native landscape
    // controller. No receiver start/resume is owned by this service.
    @MainActor private final class Calibration {
        let controller: NativeVideoFullscreenController
        weak var presenter: UIViewController?
        weak var scene: UIWindowScene?
        let originalOrientation: UIInterfaceOrientationMask?
        let deadline: TimeInterval
        let completion: (Bool) -> Void
        var presented = false
        var finishing = false
        var cancelled = false
        init(controller: NativeVideoFullscreenController, presenter: UIViewController,
             scene: UIWindowScene, orientation: UIInterfaceOrientationMask?, completion: @escaping (Bool) -> Void) {
            self.controller = controller; self.presenter = presenter; self.scene = scene
            originalOrientation = orientation
            deadline = ProcessInfo.processInfo.systemUptime + 8
            self.completion = completion
        }
    }
    private var calibration: Calibration?
    var isCalibrating: Bool { calibration != nil }
    private(set) var lastCalibrationResult: Bool?

    func hasMeasurement(scene: UIWindowScene?) -> Bool {
        guard let scene else { return false }
        return measurement(for: scene) != nil
    }

    @discardableResult
    func beginCalibration(from presenter: UIViewController, completion: @escaping (Bool) -> Void) -> Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone, calibration == nil,
              let scene = presenter.viewIfLoaded?.window?.windowScene,
              scene.activationState == .foregroundActive, presenter.presentedViewController == nil,
              presenter.transitionCoordinator == nil, !presenter.isBeingDismissed,
              !presenter.isBeingPresented else { return false }
        let controller = NativeVideoFullscreenController(orientationMask: .landscape)
        let session = Calibration(controller: controller, presenter: presenter, scene: scene,
            orientation: DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation), completion: completion)
        calibration = session
        lastCalibrationResult = nil
        let container = controller.view!
        container.backgroundColor = .systemBackground
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.startAnimating()
        indicator.accessibilityLabel = CWL("正在测量安全区…")
        let title = UILabel()
        title.text = CWL("正在测量安全区…")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0; title.textAlignment = .center
        let cancel = UIButton(type: .system)
        cancel.setTitle(CWL("取消"), for: .normal)
        cancel.addAction(UIAction { [weak self, weak session] _ in
            guard let self, let session, self.calibration === session else { return }
            self.cancelCalibration()
        }, for: .touchUpInside)
        let content = UIStackView(arrangedSubviews: [indicator, title, cancel])
        content.axis = .vertical; content.alignment = .center; content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        let safe = container.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),
            cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        presenter.present(controller, animated: true) { [weak self, weak session] in
            guard let self, let session, self.calibration === session else {
                if controller.presentingViewController != nil, !controller.isBeingDismissed {
                    controller.dismiss(animated: false)
                }
                return
            }
            guard !session.finishing else { return }
            session.presented = true
            guard !session.cancelled, controller.viewIfLoaded?.window?.windowScene === scene,
                  scene.activationState == .foregroundActive else {
                self.finishCalibration(session, measured: false); return
            }
            // As in R518, request actual UIKit landscape geometry if presentation
            // itself did not rotate. Capture still requires a settled full window.
            if !scene.interfaceOrientation.isLandscape {
                DerPlayFullscreenCoordinator.requestOrientation(.landscape, on: controller) { _ in }
            }
            self.checkCalibration(session)
        }
        // Also handle a rejected presentation that never calls its completion.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak session] in
            guard let self, let session, self.calibration === session, !session.finishing else { return }
            session.cancelled = true
            self.finishCalibration(session, measured: false)
        }
        return true
        #endif
    }

    func cancelCalibration() {
        guard let session = calibration, !session.finishing else { return }
        session.cancelled = true
        // During entry, wait for UIKit's presentation completion before dismissal.
        if session.presented || !session.controller.isBeingPresented {
            finishCalibration(session, measured: false)
        }
    }

    private func checkCalibration(_ session: Calibration) {
        guard calibration === session, !session.finishing else { return }
        let controller = session.controller
        guard !session.cancelled, let scene = session.scene,
              scene.activationState == .foregroundActive,
              controller.viewIfLoaded?.window?.windowScene === scene,
              ProcessInfo.processInfo.systemUptime < session.deadline else {
            finishCalibration(session, measured: false); return
        }
        if !controller.geometryTransitioning, let container = controller.viewIfLoaded,
           capture(owner: controller, container: container, acceptUnchanged: true) {
            finishCalibration(session, measured: true); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak session] in
            guard let self, let session else { return }
            self.checkCalibration(session)
        }
    }

    private func finishCalibration(_ session: Calibration, measured: Bool) {
        guard calibration === session, !session.finishing else { return }
        session.finishing = true
        let settled = { [weak self, weak session] in
            guard let self, let session, self.calibration === session else { return }
            self.calibration = nil
            self.lastCalibrationResult = measured
            if let presenter = session.presenter, let scene = session.scene,
               presenter.viewIfLoaded?.window?.windowScene === scene,
               scene.activationState == .foregroundActive, let mask = session.originalOrientation {
                DerPlayFullscreenCoordinator.requestOrientation(mask, on: presenter) { _ in }
            }
            session.completion(measured)
        }
        if session.controller.presentingViewController != nil {
            session.controller.dismiss(animated: true, completion: settled)
        } else { settled() }
    }
    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.preferenceKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.preferenceKey) }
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

    func clearMeasurement() {
        UserDefaults.standard.removeObject(forKey: Self.measurementKey)
        measuredScene = nil
        loadedSignature = nil
        evidence = nil
        lastCaptureAttempt = -.infinity
        lastCalibrationResult = nil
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
        guard enabled, localOnly, viewAreaIsFull, let scene,
              scene.activationState == .foregroundActive, let evidence = measurement(for: scene) else { return nil }
        return evidence.canvasRatio(for: signature(scene))
    }

    func declaration(scene: UIWindowScene?, localOnly: Bool, viewAreaIsFull: Bool,
                     width: Int, height: Int) -> LocalProtocolSafeArea? {
        guard enabled, localOnly, viewAreaIsFull, let scene,
              scene.activationState == .foregroundActive, let evidence = measurement(for: scene) else { return nil }
        return DerPlayPhysicalSafeAreaPolicy.declaration(enabled: enabled, localOnly: localOnly,
            viewAreaIsFull: viewAreaIsFull, evidence: evidence, signature: signature(scene), width: width, height: height)
    }
}
