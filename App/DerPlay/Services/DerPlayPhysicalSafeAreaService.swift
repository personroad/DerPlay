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
    }

    @discardableResult
    func capture(owner: UIViewController, container: UIView) -> Bool {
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
        guard measurement(for: scene) != sample else { return false }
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
