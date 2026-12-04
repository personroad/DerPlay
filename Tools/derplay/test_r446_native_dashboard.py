"""R446 native sizing and idempotent fullscreen exit guards.
Source tests cannot replace Apple SDK and iPhone visual acceptance.
"""
import unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method

class NativeDashboardR446(unittest.TestCase):
    def test_native_single_height_authority_and_width_proposal(self):
        dashboard=G.split('@MainActor struct DerPlayGlassDashboard: View',1)[1].split('private final class DerPlayCircularPlaybackButton',1)[0]
        for forbidden in ('GeometryReader','onPreferenceChange','maxHeight: .infinity','onRowsSizeChanged'):
            self.assertNotIn(forbidden,dashboard)
        for forbidden in ('homeDashboardHeightConstraint','homeDashboardMeasuredRows','measureHomeDashboardHeight','applyHomeDashboardHeight'):
            self.assertNotIn(forbidden,C)
        self.assertIn('.frame(width: state.layoutWidth, alignment: .topLeading)',dashboard)
        self.assertIn('.fixedSize(horizontal: false, vertical: true)',dashboard)
        width=method(C,'updateHomeDashboardColumnWidth')
        self.assertLess(width.index('widthConstraint.constant = targetWidth'),width.index('glassDashboardState.layoutWidth = targetWidth'))
        self.assertIn('homeDashboardHost?.view.invalidateIntrinsicContentSize()',width)
        host=method(C,'makeDerPlayConnectionPanel')
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',host)
        self.assertIn('host.view.setContentHuggingPriority(.required, for: .vertical)',host)
        self.assertIn('host.view.setContentCompressionResistancePriority(.required, for: .vertical)',host)
    def test_native_animation_only_for_visible_home_content(self):
        policy=C.split('private var homeDashboardCanAnimateContent:',1)[1].split('private func scheduleHomeDashboardLayout',1)[0]
        for guard in ('homePreviewHasAppeared','applicationState == .active','presentedViewController == nil','!UIAccessibility.isReduceMotionEnabled','rootFullscreenMask == nil','inlineGeometryTransitionID == nil','!inlinePortraitRecoveryPending','fullscreenContainer == nil'):
            self.assertIn(guard,policy)
        self.assertIn('glassDashboardState.animatesContentChanges = false',method(C,'beginRootFullscreen'))
        rotation=C.split('override func viewWillTransition(to size:',1)[1].split('private func applyRootFullscreenRotationDestination',1)[0]
        self.assertLess(rotation.index('glassDashboardState.animatesContentChanges = false'),rotation.index('coordinator.animate'))
        self.assertNotIn('UIView.animate',method(C,'scheduleHomeDashboardLayout'))
    def test_exit_does_not_republish_or_reinsert_after_coordinated_restore(self):
        settle=method(C,'settleRootFullscreen')
        self.assertIn('if rootFullscreenMounted || !frozenHomeViewportConstraints.isEmpty {\n                unmountRootFullscreen()',settle)
        unmount=method(C,'unmountRootFullscreen')
        self.assertIn('if !frozenHomeViewportConstraints.isEmpty {',unmount)
        self.assertLess(unmount.index('homeDashboardHost?.view.invalidateIntrinsicContentSize()'),unmount.index('updateVideoAspect()'))
        order=method(C,'restoreRootPreviewHostOrder')
        self.assertLess(order.index('hostIndex + 1 != layerIndex'),order.index('insertSubview(persistentVideoHost, belowSubview: layer)'))
        self.assertIn('layoutPersistentVideoCard()',order)
        self.assertIn('refreshInlineInteraction()',settle)

if __name__=='__main__': unittest.main()
