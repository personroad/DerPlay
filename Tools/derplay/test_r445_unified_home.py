"""R445 visual hierarchy, one coordinator and natural native row sizing (R446 supersedes measurement cache).
Source integration guards only: native layout and visual timing require an iPhone.
"""
import unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method

class UnifiedHomeR445(unittest.TestCase):
    def test_title_backdrop_scroll_video_and_controls_share_parent(self):
        for token in ('view.addSubview(homeVisualContainer)',
                      'homeVisualContainer.insertSubview(backdrop.view, at: 0)',
                      'homeVisualContainer.addSubview(derPlayTitle)',
                      'homeVisualContainer.addSubview(scroll)',
                      'homeVisualContainer.addSubview(footer)',
                      'homeVisualContainer.addSubview(persistentVideoHost)',
                      'homeVisualContainer.addSubview(connectionLayer)'):
            self.assertIn(token,C)
        self.assertIn('scroll.topAnchor.constraint(equalTo: derPlayTitle.bottomAnchor)',C)
        self.assertNotIn('navigationItem.titleView = derPlayTitle',C)
        self.assertIn('persistentVideoHost.superview === homeVisualContainer',method(C,'layoutPersistentVideoCard'))
        self.assertIn('persistentVideoHost.frame = homeVisualContainer.bounds',method(C,'layoutPersistentVideoCard'))
        self.assertEqual(C.count('persistentVideoHost.addSubview(inlineVideoContainer)'),1)
        self.assertIn('let frame = homeViewportGuide.layoutFrame',method(C,'freezeHomeViewport'))
        self.assertIn('homeViewportGuide.heightAnchor.constraint(equalToConstant: frame.height)',method(C,'freezeHomeViewport'))
        self.assertNotIn('[scroll, footer, derPlayTitle]',method(C,'freezeHomeViewport'))

    def test_cross_direction_uses_root_and_commits_in_coordinator(self):
        show=method(C,'showFullscreen')
        self.assertLess(show.index('!rootOrientationMatches(mask, scene: scene) || !rootViewportMatches(mask)'),show.index('beginRootFullscreen(mask: mask)'))
        self.assertLess(show.index('beginRootFullscreen(mask: mask)'),show.index('NativeVideoFullscreenController(orientationMask: mask)'))
        self.assertNotIn('nativeCrossOrientationActive = true',show)
        rotation=C.split('override func viewWillTransition(to size:',1)[1].split('private func applyRootFullscreenRotationDestination',1)[0]
        self.assertLess(rotation.index('coordinator.animate(alongsideTransition:'),rotation.index('self.applyRootFullscreenRotationDestination()'))
        self.assertLess(rotation.index('self.applyRootFullscreenRotationDestination()'),rotation.index('self.finishInlineGeometryTransition(id)'))
        self.assertNotIn('animateRootCardWithoutRotation',rotation)
        self.assertNotIn('homeBackdropController?.view.isHidden',rotation)
        for name in ('mountRootFullscreen','unmountRootFullscreen'):
            self.assertNotIn('setNavigationBarHidden',method(C,name))
        self.assertIn('fullscreenExitRotationID == nil, inlineGeometryTransitionID != nil',method(C,'layoutPersistentVideoCard'))

    def test_card_rows_and_native_intrinsic_size_use_current_content(self):
        expanded=G.split('private var expandedRows:',1)[1].split('@ViewBuilder var body',1)[0]
        self.assertIn('rows.fixedSize(horizontal: false, vertical: true)',expanded)
        self.assertNotIn('DerPlayDashboardRowsMeasurement',G)
        self.assertNotIn('homeDashboardMeasuredRows',C)
        self.assertNotIn('homeDashboardHeightConstraint',C)
        status=method(C,'refreshDashboardStatus')
        self.assertLess(status.index('performHomeLayoutMutation(animated:'),status.index('glassDashboardState.content = content'))
        self.assertLess(status.index('glassDashboardState.content = content'),status.index('invalidateIntrinsicContentSize()'))
        self.assertIn('content.statusLines = lines',status)

    def test_card_material_and_stable_preview_remain(self):
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertNotIn('sizingOptions = []',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('stack.spacing = stackSpacing',C)
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)
        self.assertIn('expandedRows.glassEffect(.regular, in: .rect(cornerRadius: 23))',G)
        self.assertIn('expandedRows.background(.ultraThinMaterial',G)
        self.assertIn('self.updateVideoAspect()',method(C,'scheduleHomeDashboardLayout'))
        self.assertNotIn('animatesContentChanges',G)

if __name__=='__main__': unittest.main()
