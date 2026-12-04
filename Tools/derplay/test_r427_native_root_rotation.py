"""R427 source guards for one native root rotation path; UIKit animation still needs device acceptance."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
C = (ROOT / 'App/ReceiverViewController.swift').read_text()
A = (ROOT / 'App/AppDelegate.swift').read_text()
G = (ROOT / 'App/DerPlayGlassUI.swift').read_text()


def method(name):
    return C.split('private func ' + name + '(', 1)[1].split('\n    private func ', 1)[0]


class NativeRootRotationTests(unittest.TestCase):
    def test_window_has_matching_gradient_backing_before_visible(self):
        self.assertIn('final class DerPlayWindowBackdropView: UIView', G)
        for token in ('baseGradient.startPoint = CGPoint(x: 0, y: 0)',
                      'baseGradient.endPoint = CGPoint(x: 1, y: 1)',
                      'radialGlow.type = .radial',
                      'UIColor(red: 0.91, green: 0.94, blue: 0.96, alpha: 1)',
                      'UIColor(red: 0.71, green: 0.75, blue: 0.79, alpha: 1)'):
            self.assertIn(token, G)
        self.assertLess(A.index('window.insertSubview(backdrop, at: 0)'), A.index('window.makeKeyAndVisible()'))
        self.assertIn('navigation.view.backgroundColor = .clear', A)
        self.assertIn('navigation.view.isOpaque = false', A)

    def test_root_backdrop_stays_in_common_hierarchy_during_native_transition(self):
        transition = C.split('override func viewWillTransition(to size:', 1)[1].split('\n    override func viewDidAppear', 1)[0]
        self.assertNotIn('homeBackdropController?.view.isHidden =', transition)
        self.assertIn('homeVisualContainer.insertSubview(backdrop.view, at: 0)', C)
        self.assertIn('window.insertSubview(backdrop, at: 0)', A)

    def test_toolbar_does_not_reconcile_its_frame_during_root_rotation(self):
        layer = G.split('final class ConnectionControlLayer:', 1)[1]
        for token in ('layoutReconciliationSuspended = false',
                      'func setLayoutReconciliationSuspended(_ suspended: Bool)',
                      'guard !layoutReconciliationSuspended else { return }',
                      'guard !layoutReconciliationSuspended else { pendingLayout = true; return }'):
            self.assertIn(token, layer)
        begin = method('beginRootFullscreen')
        self.assertIn('connectionControlLayer?.setLayoutReconciliationSuspended(true)', begin)
        layout = C.split('override func viewDidLayoutSubviews()', 1)[1].split('\n    override func viewSafeAreaInsetsDidChange', 1)[0]
        self.assertIn('let homeGeometryIsFrozen = rootFullscreenMask != nil || inlineGeometryTransitionID != nil || inlinePortraitRecoveryPending', layout)
        self.assertIn('if !homeGeometryIsFrozen', layout)

    def test_root_exit_restores_home_in_system_rotation(self):
        transition = C.split('override func viewWillTransition(to size:', 1)[1].split('\n    override func viewDidAppear', 1)[0]
        self.assertLess(transition.index('self.applyRootFullscreenRotationDestination()'), transition.index('self.finishInlineGeometryTransition(id)'))
        self.assertNotIn('self.animateRootCardWithoutRotation(id: transition)', transition)
        destination=method('applyRootFullscreenRotationDestination')
        self.assertIn('unmountRootFullscreen()', destination)
        self.assertIn('mountRootFullscreen()', destination)
        self.assertIn('connectionControlLayer?.reconcileRootTransitionLayout()', destination)
        settle = method('settleRootFullscreen')
        self.assertIn('if fullscreenExitRotationID != nil', settle)
        self.assertIn('unmountRootFullscreen()', settle)
        self.assertLess(settle.index('unmountRootFullscreen()'), settle.index('rootFullscreenMask = nil'))

    def test_video_uses_native_destination_geometry_during_entry_and_exit(self):
        destination = method('rootFullscreenDestinationReady')
        self.assertIn('rootRotationDestinationSize', destination)
        self.assertIn('matchesRotatingFullWindowDestination', destination)
        insets = method('fullscreenVideoInsets')
        self.assertIn('rootFullscreenDestinationReady(in: container)', insets)
        geometry = method('updateFullscreenSurfaceGeometry')
        self.assertIn('(rootFullscreenMounted && inlineGeometryTransitionID != nil)', geometry)

    def test_root_fullscreen_uses_system_scene_geometry_request(self):
        request = method('requestRootFullscreenGeometry')
        self.assertIn('scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))', request)
        self.assertIn('rootFullscreenMask = mask', method('beginRootFullscreen'))
        self.assertIn('override var supportedInterfaceOrientations: UIInterfaceOrientationMask', C)


if __name__ == '__main__':
    unittest.main(verbosity=2)
