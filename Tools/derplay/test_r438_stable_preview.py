"""R438 design is superseded: live effective dimensions drive a full-width row."""
import unittest
from test_glass_ui import CONTROLLER as C, method

class StablePreviewTests(unittest.TestCase):
    def test_dimension_memory_store_is_instantiated_by_controller(self):
        self.assertEqual(C.count("private let homePreviewDimensionMemory = HomePreviewDimensionMemory()"), 1)
        self.assertIn("struct HomePreviewDimensionMemory {", C)

    def test_waiting_and_stopped_use_mode_memory_before_default_plan(self):
        stable=method(C,'stableHomePreviewDimensions')
        self.assertLess(stable.index('liveHomePreviewDimensions()'),stable.index('rememberedHomePreviewDimensions()'))
        self.assertLess(stable.index('rememberedHomePreviewDimensions()'),stable.index('planDisplay(for: targetScreen)'))
        self.assertIn('rememberHomePreviewDimensions(live)',stable)
        self.assertIn('homePreviewDimensionMemory.read(scope: currentPreferenceScope, mode: outputMode.rawValue)',method(C,'rememberedHomePreviewDimensions'))
        self.assertIn('outputMode.rawValue',method(C,'homePreviewMemoryKey'))
    def test_no_external_aspect_fit_or_second_black_backing(self):
        layout=method(C,'layoutPersistentVideoCard')
        self.assertIn('inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)',layout)
        self.assertNotIn('fitHomePreviewContent',layout)
        self.assertNotIn('pictureWidth = min(',layout)
        self.assertNotIn('inlinePreviewBacking',C)
        self.assertIn('videoHeight = inlineVideoShadow.heightAnchor.constraint(equalTo: inlineVideoShadow.widthAnchor',C)
    def test_placeholder_and_live_renderer_share_exact_row(self):
        setup=method(C,'configureDerPlayPreview')
        for edge in ('leading','trailing','top','bottom'):
            self.assertIn(f'derPlayPreviewPlaceholder.{edge}Anchor.constraint(equalTo: inlineVideoShadow.{edge}Anchor)',setup)
        self.assertEqual(C.count('stack.insertArrangedSubview(inlineVideoShadow, at: 0)'),1)
        self.assertNotIn('stack.insertArrangedSubview(derPlayPreviewPlaceholder',C)
    def test_card_height_uses_live_natural_size_and_exact_gap(self):
        policy=method(C,'homePreviewPresentation')
        self.assertIn('homeDashboardHost?.view.intrinsicContentSize.height',policy)
        self.assertIn('stackSpacing',policy)
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)
        self.assertNotIn('scaledValue(for: 220',policy)
    def test_only_one_uikit_layout_animation_owns_preview_and_card(self):
        body=method(C,'performHomeLayoutMutation')
        self.assertIn('UIViewPropertyAnimator(duration: 0.38',body)
        self.assertIn('self.view.layoutIfNeeded()',body)
        self.assertIn('self.layoutPersistentVideoCard()',body)
        self.assertIn('animator.addAnimations(applyLayout)',body)
        self.assertIn('self.scheduleHomeDashboardLayout()',body)
        self.assertNotIn('homeDashboardRefreshAfterAnimation',C)
        self.assertIn('self.updateVideoAspect()',method(C,'refreshDashboardStatus'))
        self.assertIn('self.homeDashboardHost?.view.layoutIfNeeded()',body)

if __name__=='__main__': unittest.main()
