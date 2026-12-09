// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

/// Capture only a settled, real fullscreen iPhone window. The original R518
/// geometry model is reused; measurement is process-local, never guessed from a
/// device model or a rotated portrait view. Changes apply on the next startup.
@MainActor final class DerPlayPhysicalSafeAreaService {
    private static let preferenceKey = "derplay.localPhysicalSafeArea.enabled"
    private weak var measuredScene: UIWindowScene?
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
        guard sample.protocolSafeArea(for: current, rasterWidth: 1280, rasterHeight: 720) != nil else { return false }
        guard measuredScene !== scene || evidence != sample else { return false }
        measuredScene = scene
        evidence = sample
        return true
        #endif
    }

    func canvasRatio(scene: UIWindowScene?, localOnly: Bool, viewAreaIsFull: Bool) -> (width: Int, height: Int)? {
        guard enabled, localOnly, viewAreaIsFull, let scene, measuredScene === scene,
              scene.activationState == .foregroundActive, let evidence else { return nil }
        return evidence.canvasRatio(for: signature(scene))
    }

    func declaration(scene: UIWindowScene?, localOnly: Bool, viewAreaIsFull: Bool,
                     width: Int, height: Int) -> LocalProtocolSafeArea? {
        guard let scene, measuredScene === scene, scene.activationState == .foregroundActive else { return nil }
        return DerPlayPhysicalSafeAreaPolicy.declaration(enabled: enabled, localOnly: localOnly,
            viewAreaIsFull: viewAreaIsFull, evidence: evidence, signature: signature(scene), width: width, height: height)
    }
}
