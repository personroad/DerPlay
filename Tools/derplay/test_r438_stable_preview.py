"""R438: production Foundation geometry plus source integration checks.
UIKit appearance, rotation and actual touch delivery require an iPhone.
"""
import subprocess, tempfile, unittest
from pathlib import Path
from test_glass_ui import CONTROLLER as C, method

class StablePreviewTests(unittest.TestCase):
    def test_outer_geometry_is_frozen_across_session_events(self):
        stable=method(C,'stableHomePreviewDimensions')
        self.assertLess(stable.index('if let target = homePreviewTarget { return target }'), stable.index('planDisplay(for: targetScreen)'))
        self.assertIn('plannedHomePreviewCrop(for: plan)',stable)
        for name in ('updateVideoAspect','scheduleHomePreviewSpaceRecheck','updateInlineSurfaceGeometry'):
            body=method(C,name)
            self.assertIn('stableHomePreviewDimensions()',body)
            self.assertNotIn('homePreviewTarget = nil',body)
        for name in ('stop','toggleReceiver','restartCarPlay','modeChanged','refreshDerPlayPanel','refreshDashboardStatus','captureLocalDisplayEvidence','foregrounded','unmountRootFullscreen'):
            self.assertNotIn('invalidateHomePreviewForUserGeometryChange',method(C,name))
        self.assertEqual(C.count('homePreviewTarget = nil'),1)
        self.assertEqual(C.count('homePreviewTarget = target'),1)
    def test_user_geometry_edits_can_change_target_not_unrelated_settings(self):
        key=method(C,'homePreviewSettingsKey')
        for token in ('currentPreferenceScope','modeControl.selectedSegmentIndex','resolutionControl.selectedSegmentIndex','sizeModeControl.selectedSegmentIndex','selectedAspectRatio?.title','orientationControl.selectedSegmentIndex','selectedZeehoCanvas.rawValue'):
            self.assertIn(token,key)
        for token in ('liveDisplay','reportedScreen','lightLevel','statusLabel','frameRateControl','codecControl'):
            self.assertNotIn(token,key)
        self.assertIn('guard force || homePreviewTargetSettings != key else { return }',method(C,'invalidateHomePreviewForUserGeometryChange'))
        for name in ('displaySettingChanged','videoOutputToggled','orientationChanged','zeehoVideoSettingsChanged','headUnitOutputChanged','userConnectionModeChanged'):
            body=method(C,name)
            self.assertLess(body.index('invalidateHomePreviewForUserGeometryChange()'),body.index('updateVideoAspect()'))
    def test_initial_layout_is_immediate_and_both_card_radii_match(self):
        layout=method(C,'viewDidLayoutSubviews')
        self.assertLess(layout.index('prepareLocalDisplayGeometry(for: scene)'),layout.index('updateVideoAspect()'))
        self.assertIn('!initial && homePreviewHasAppeared',method(C,'updateVideoAspect'))
        self.assertIn('homePreviewHasAppeared = true',method(C,'viewDidAppear'))
        for token in ('placeholderPicture.layer.cornerRadius','inlineVideoContainer.layer.cornerRadius','inlinePreviewBacking.layer.cornerRadius'):
            self.assertIn(token+' = Self.homePreviewCornerRadius',C)
        self.assertIn('inlineVideoContainer.layer.cornerRadius = 0',method(C,'mountRootFullscreen'))
        self.assertIn('inlineVideoContainer.layer.cornerRadius = Self.homePreviewCornerRadius',method(C,'unmountRootFullscreen'))
    def test_dashboard_growth_does_not_change_portrait_limit(self):
        start=C.index('    private func homePreviewPresentation(width: Int,')
        end=C.index('    // Only compare',start)
        policy=C[start:end]
        self.assertIn('scroll.bounds.height - reserve - 16 - 32 - 24',policy)
        self.assertIn('UIFontMetrics(forTextStyle: .body).scaledValue(for: 220',policy)
        for token in ('homeDashboardHeightConstraint','card.bounds','state.content'):
            self.assertNotIn(token,policy)
        self.assertNotIn('updateVideoAspect()',method(C,'scheduleHomeDashboardLayout'))
    def test_actual_swift_aspect_fit_including_portrait_and_zero_space(self):
        start=C.index('    private static func fitHomePreviewContent(')
        end=C.index('    // R446: SwiftUI supplies the natural height',start)
        policy=C[start:end].replace('private static func','static func',1)
        code='import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\nenum Policy {\n'+policy+'}\n'+'''
var checks = 0
func check(_ condition: Bool) { precondition(condition); checks += 1 }
for outer in [CGRect(x: 16,y: 80,width: 370,height: 158), CGRect(x: 90,y: 80,width: 220,height: 350), CGRect(x: 5,y: 3,width: 100,height: 100), .zero] {
    for ratio: CGFloat in [0.4,9.0/16,0.75,1,4.0/3,16.0/9,2.33,4,0,-1,.infinity,.nan] {
        let result = Policy.fitHomePreviewContent(in: outer, ratio: ratio)
        if outer.isEmpty || ratio <= 0 || !ratio.isFinite { check(result == .zero); continue }
        check(abs(result.width/result.height-ratio) < 0.000001)
        check(result.width <= outer.width + 0.000001 && result.height <= outer.height + 0.000001)
        check(abs(result.midX-outer.midX) < 0.000001 && abs(result.midY-outer.midY) < 0.000001)
        check(abs(result.width-outer.width) < 0.000001 || abs(result.height-outer.height) < 0.000001)
    }
}
print("R438 production aspect-fit policy: \\(checks) assertions passed")
'''
        with tempfile.TemporaryDirectory() as tmp:
            src=Path(tmp)/'main.swift'; src.write_text(code)
            exe=Path(tmp)/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(src),'-o',str(exe)],check=True,timeout=60)
            subprocess.run([str(exe)],check=True,timeout=15)
    def test_inner_crop_keeps_real_raster_and_input_viewport(self):
        inline=method(C,'updateInlineSurfaceGeometry')
        self.assertIn('let crop = eligibleInlineCrop',inline)
        self.assertIn('videoSurface.reportedVideoPresentationSize',inline)
        self.assertIn('appliedInlineRaster == raster',inline)
        self.assertIn('CGFloat(plan.width) / CGFloat(crop.width)',inline)
        self.assertIn('CGFloat(plan.height) / CGFloat(crop.height)',inline)
        layout=method(C,'layoutPersistentVideoCard')
        self.assertIn('Self.fitHomePreviewContent(in: outer, ratio: inlineContentRatio)',layout)
        self.assertIn('persistentVideoHost.visibleRect(of: inlineVideoContainer)',layout)
        self.assertIn('videoSurface.setPreviewInteractionViewport(visible.map',layout)
        self.assertIn('inlinePreviewBacking.isUserInteractionEnabled = false',C)
        self.assertIn('let rect = inlinePreviewBacking.frame',method(C,'updateInlinePreviewShadow'))
        self.assertIn('target = persistentVideoHost.bounds',layout)
        self.assertNotIn('addSubview(videoSurface)',layout)

if __name__=='__main__': unittest.main()
