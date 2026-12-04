"""R430 integration guards; animation must be verified on an iPhone."""
import unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method

class HomeTransitionTests(unittest.TestCase):
    def test_dashboard_height_animates_without_resizing_preview(self):
        body=method(C,'scheduleHomeDashboardLayout')
        self.assertLess(body.index('self.homeLayoutTransactionActive = true'), body.index('self.homeDashboardHost?.view.layoutIfNeeded()'))
        self.assertLess(body.index('self.homeDashboardHost?.view.layoutIfNeeded()'), body.index('UIView.animate(withDuration: 0.38'))
        self.assertLess(body.index('self.homeLayoutTransactionActive = false'), body.index('self.layoutPersistentVideoCard()'))
        self.assertIn('self.updateVideoAspect()',body)
        self.assertIn('UIView.animate(withDuration: 0.38',body)
        self.assertIn('!homeLayoutTransactionActive',method(C,'updateVideoAspect'))
        self.assertIn('homePreviewAnimationID = (animate || inSharedTransaction) ? animationID : nil',method(C,'updateVideoAspect'))
        self.assertNotIn('homeDashboardHeightConstraint',C)
    def test_dashboard_content_has_single_reduce_motion_aware_height_transition(self):
        outer=G.split('@ViewBuilder var body: some View {',1)[1].split('private var fallback:',1)[0]
        self.assertNotIn('.animation(',outer)
        self.assertNotIn('contentTransition(.opacity)',outer)
        self.assertIn('!UIAccessibility.isReduceMotionEnabled',C.split('private var homeDashboardCanAnimateContent:',1)[1].split('private func scheduleHomeDashboardLayout',1)[0])
        self.assertIn('scheduleHomeDashboardLayout()',method(C,'refreshDashboardStatus'))
    def test_dashboard_intrinsic_rows_report_shrink_without_host_resize(self):
        expanded=G.split('private var expandedRows: some View {',1)[1].split('@ViewBuilder var body',1)[0]
        self.assertIn('rows.fixedSize(horizontal: false, vertical: true)',expanded)
        self.assertNotIn('GeometryReader',expanded)
        self.assertNotIn('maxHeight:',expanded)
        self.assertNotIn('homeDashboardMeasuredRows',C)
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('glassDashboardState.layoutWidth = targetWidth',method(C,'updateHomeDashboardColumnWidth'))
        self.assertIn('invalidateIntrinsicContentSize()',method(C,'refreshDashboardStatus'))
    def test_dashboard_top_anchor_and_single_outer_height_owner(self):
        outer=G.split('@ViewBuilder var body: some View {',1)[1].split('private var fallback:',1)[0]
        self.assertIn('.frame(width: state.layoutWidth, alignment: .topLeading)',outer)
        self.assertIn('.fixedSize(horizontal: false, vertical: true)',outer)
        self.assertNotIn('maxHeight:',outer)
        self.assertIn('host.view.setContentHuggingPriority(.required, for: .vertical)',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('stack.spacing = stackSpacing',C)
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)
        self.assertIn('stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16)',C)
    def test_native_exit_commits_destination_during_rotation(self):
        body=C.split('override func viewWillTransition(to size:',1)[1].split('private func applyRootFullscreenRotationDestination',1)[0]
        self.assertLess(body.index('self.applyRootFullscreenRotationDestination()'),body.index('self.finishInlineGeometryTransition(id)'))
        self.assertNotIn('self.animateRootCardWithoutRotation(id: transition)',body)
        self.assertIn('connectionControlLayer?.reconcileRootTransitionLayout()',method(C,'applyRootFullscreenRotationDestination'))
        restore=method(C,'unmountRootFullscreen')
        self.assertIn('guard rootFullscreenMounted else {',restore)
        self.assertIn('if !frozenHomeViewportConstraints.isEmpty {',restore)
        self.assertLess(restore.index('updateHomeDashboardColumnWidth()'),restore.index('homeDashboardHost?.view.invalidateIntrinsicContentSize()'))
        self.assertLess(restore.index('homeDashboardHost?.view.invalidateIntrinsicContentSize()'),restore.index('updateVideoAspect()'))
        self.assertIn('homeLayoutTransactionActive = true',restore)
        self.assertIn('homeLayoutTransactionActive = false',restore)
    def test_toolbar_renders_in_system_transaction_without_unlocking(self):
        body=method(G,'reconcileRootTransitionLayout')
        self.assertIn('rootTransitionLayoutActive = true',body)
        self.assertIn('defer { rootTransitionLayoutActive = false }',body)
        self.assertIn('render(progress)',body)
        self.assertNotIn('performWithoutAnimation',body)
        self.assertIn('guard !layoutReconciliationSuspended || rootTransitionLayoutActive',method(G,'render'))
        self.assertIn('var acceptsPlaybackTap: Bool { !layoutReconciliationSuspended',G)
if __name__=='__main__': unittest.main()
