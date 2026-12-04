"""R440 source integration guards; UIKit actual synchronization is device-only."""
import unittest
from pathlib import Path
C=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
def method(name):
    return C.split('private func '+name+'(',1)[1].split('\n    private func ',1)[0]
class CrossOrientationZoomTests(unittest.TestCase):
    def test_cross_orientation_uses_root_and_native_zoom_requires_stable_source(self):
        b=method('canUseSettledLocalNativeZoom')
        for t in ('#available(iOS 18.0','rootOrientationMatches(mask, scene: scene)','rootViewportMatches(mask)','visible.contains(source)','homePreviewAnimationID == nil'):
            self.assertIn(t,b)
        b=method('canAttemptNativeCrossOrientation')
        for t in ('!nativeCrossOrientationRejected','--disable-cross-orientation-zoom','scene.interfaceOrientation == .portrait','rootViewportMatches(.portrait)','!UIAccessibility.isReduceMotionEnabled','!homeDashboardLayoutPending','!homePreviewRecheckPending','frozenHomeViewportConstraints.isEmpty'):
            self.assertIn(t,b)
        b=method('showFullscreen')
        self.assertLess(b.index('beginRootFullscreen(mask: mask)'),b.index('NativeVideoFullscreenController(orientationMask: mask)'))
        self.assertIn('if !rootOrientationMatches(mask, scene: scene) || !rootViewportMatches(mask)',b)
        self.assertNotIn('nativeCrossOrientationActive = true',b)
        self.assertIn('freezeHomeViewport()',method('beginRootFullscreen'))
    def test_one_presentation_no_pre_rotation(self):
        b=method('showFullscreen')
        for t in ('controller.preferredTransition = .zoom(options: options)','options.interactiveDismissShouldBegin = { _ in false }','if !self.nativeCrossOrientationActive {','self.present(controller, animated: true)','self.scheduleNativeCrossOrientationReconciliation()'):
            self.assertIn(t,b)
        self.assertEqual(b.count('self.present(controller, animated: true)'),1)
        self.assertNotIn('requestGeometryUpdate(',b)
        self.assertNotIn('beginLocalZoomOrientation(entryID',b)
        self.assertNotIn('H264Surface()',b)
        m=C.split('override var supportedInterfaceOrientations:',1)[1].split('private func refreshConnectionButtonMaterials',1)[0]
        self.assertIn('if nativeCrossOrientationActive, fullscreenExitRotationID == nil, fullscreenEntryID != nil',m)
        self.assertIn('return UIInterfaceOrientationMask.portrait.union(.landscape)',m)
    def test_settled_destination_or_restore_no_second_rotation(self):
        b=method('scheduleNativeCrossOrientationReconciliation')
        for t in ('self.fullscreenController === controller','self.fullscreenEntryID == nil','self.fullscreenExitRotationID == nil','coordinator.animate(alongsideTransition: nil)','!controller.geometryTransitioning','self.inlineGeometryTransitionID == nil','self.nativeCrossOrientationDestinationMatches(controller)','self.nativeCrossOrientationRejected = true','self.dismissNativeFullscreen(animated: false)','self.nativeCrossOrientationReady = true','self.refreshFullscreenInteraction()'):
            self.assertIn(t,b)
        self.assertNotIn('asyncAfter',b)
        self.assertNotIn('requestGeometryUpdate',b)
        d=method('nativeCrossOrientationDestinationMatches')
        for t in ('rootOrientationMatches(controller.orientationMask, scene: scene)','container.bounds.width > container.bounds.height','matchesFullWindowDestination','window.bounds','scene.coordinateSpace.bounds'):
            self.assertIn(t,d)
    def test_frozen_geometry_and_cleanup(self):
        self.assertIn('|| nativeCrossOrientationActive',method('viewDidLayoutSubviews') if 'private func viewDidLayoutSubviews(' in C else C.split('override func viewDidLayoutSubviews()',1)[1].split('override func viewSafeAreaInsetsDidChange',1)[0])
        self.assertIn('if nativeCrossOrientationActive && fullscreenExitRotationID == nil { return }',method('updateVideoAspect'))
        self.assertIn('if nativeCrossOrientationActive, fullscreenExitRotationID == nil { return }',method('layoutPersistentVideoCard'))
        release=method('releaseNativeCrossOrientationHomeFreeze')
        for t in ('nativeCrossOrientationActive = false','nativeCrossOrientationReady = false','nativeCrossOrientationReconciliationScheduled = false','thawHomeViewport()','refreshDashboardStatus()'):
            self.assertIn(t,release)
        for name in ('abortNativeFullscreenEntry','dismissNativeFullscreen'):
            b=method(name); self.assertLess(b.index('releaseNativeCrossOrientationHomeFreeze()'),b.index('restoreInlineVideoSurface()'))
        self.assertNotIn('releaseNativeCrossOrientationHomeFreeze()',method('cancelNativeFullscreenDismissal'))
    def test_input_pip_and_renderer_guards(self):
        for name in ('refreshFullscreenInteraction','refreshLiveBMSInteraction','fullscreenVideoInsets'):
            self.assertIn('nativeCrossOrientationReady && inlineGeometryTransitionID == nil',method(name))
        self.assertIn('self.installFullscreenSurface(in: controller.view)',method('coordinateNativeZoomEntry'))
        self.assertIn('restoreInlineVideoSurface()',method('prepareNativeZoomReturn'))
        p=method('preparePictureInPictureReturnLayout')
        self.assertIn('fullscreenController?.viewIfLoaded?.window ?? viewIfLoaded?.window',p)
        self.assertIn('nativeCrossOrientationDestinationMatches(controller)',p)
        self.assertNotIn('requestGeometryUpdate',p)
        self.assertIn('scheduleNativeCrossOrientationReconciliation()',method('foregrounded'))
if __name__=='__main__': unittest.main()
