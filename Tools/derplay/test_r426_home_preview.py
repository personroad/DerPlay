"""R451: actual frame-sized preview, mode memory and portrait preview rotation.
Swift policy is executed on the host; UIKit animation still needs an iPhone.
"""
import subprocess, tempfile, unittest
from pathlib import Path
from test_glass_ui import CONTROLLER as C, method

class HomePreviewPolicyTests(unittest.TestCase):
    def test_actual_swift_presentation_policy_rotates_before_footer_space_is_consumed(self):
        start=C.index('    private static func homePreviewPresentation(width: CGFloat,')
        end=C.index('    private func homePreviewPresentation(width: Int,',start)
        policy=C[start:end].replace('private static func','static func',1)
        swift = """import Foundation
enum Policy {
""" + policy + """}
var checks = 0
func check(_ condition: Bool) { precondition(condition); checks += 1 }
func p(_ w: CGFloat, _ h: CGFloat, _ col: CGFloat, _ available: CGFloat?) -> (ratio: CGFloat, rotated: Bool, rowAspect: CGFloat) {
    Policy.homePreviewPresentation(width:w,height:h,columnWidth:col,availableHeight:available)
}
for col: CGFloat in [288,343,358,370,398,720] {
    for ratio: CGFloat in [0.2,0.4,9.0/16,0.75,0.95,1,4.0/3,16.0/9,21.0/9] {
        let natural = col / ratio
        for available: CGFloat? in [nil, -20, 0, 100, natural-1, natural, natural+1, 1200] {
            let result = p(1000*ratio,1000,col,available)
            let expectedRotation = ratio < 1 && available != nil && natural > max(0,available!)
            check(result.rotated == expectedRotation)
            check(abs(result.ratio * result.rowAspect - 1) < 0.000001)
            check(abs(col * result.rowAspect - (result.rotated ? col*ratio : natural)) < 0.000001)
            if result.rotated { check(result.ratio > 1 && result.rowAspect < 1) }
        }
    }
}
let bad = Policy.homePreviewPresentation(width:0,height:0,columnWidth:370,availableHeight:100)
check(!bad.rotated && bad.ratio == 1 && bad.rowAspect == 1)
print("R451 live preview policy: \\(checks) assertions passed")
"""
        with tempfile.TemporaryDirectory() as tmp:
            src=Path(tmp)/'main.swift'; src.write_text(swift)
            exe=Path(tmp)/'policy'
            subprocess.run(['swiftc','-swift-version','5',str(src),'-o',str(exe)],check=True,timeout=60)
            subprocess.run([str(exe)],check=True,timeout=15)

    def test_actual_swift_dimension_memory_is_persistent_and_isolated_by_mode(self):
        start=C.index('struct HomePreviewDimensionMemory {')
        end=C.index('// R242: a saved browser record',start)
        model=C[start:end]
        swift = """import Foundation
""" + model + """
let suite = "R451-test-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
let store = HomePreviewDimensionMemory(defaults: defaults)
precondition(store.read(scope: "phone", mode: 0) == nil)
store.save(width: 1920, height: 1080, scope: "phone", mode: 0)
precondition(store.read(scope: "phone", mode: 0)?.width == 1920)
precondition(store.read(scope: "phone", mode: 0)?.height == 1080)
precondition(store.read(scope: "phone", mode: 1) == nil)
precondition(store.read(scope: "tablet", mode: 0) == nil)
store.save(width: 1280, height: 720, scope: "phone", mode: 1)
precondition(store.read(scope: "phone", mode: 1)?.width == 1280)
store.save(width: 0, height: 720, scope: "phone", mode: 0)
precondition(store.read(scope: "phone", mode: 0)?.width == 1920)
store.save(width: 17000, height: 720, scope: "phone", mode: 0)
precondition(store.read(scope: "phone", mode: 0)?.height == 1080)
print("R451 dimension memory: 9 assertions passed")
defaults.removePersistentDomain(forName: suite)
"""
        with tempfile.TemporaryDirectory() as tmp:
            src=Path(tmp)/'main.swift'; src.write_text(swift)
            exe=Path(tmp)/'memory'
            subprocess.run(['swiftc','-swift-version','5',str(src),'-o',str(exe)],check=True,timeout=60)
            subprocess.run([str(exe)],check=True,timeout=15)

    def test_one_permanent_arranged_preview_row(self):
        self.assertEqual(C.count('stack.insertArrangedSubview(inlineVideoShadow, at: 0)'),1)
        self.assertNotIn('stack.insertArrangedSubview(derPlayPreviewPlaceholder',C)
        setup=method(C,'configureDerPlayPreview')
        self.assertIn('inlineVideoShadow.addSubview(derPlayPreviewPlaceholder)',setup)
        self.assertIn('derPlayPreviewPlaceholder.leadingAnchor.constraint(equalTo: inlineVideoShadow.leadingAnchor)',setup)
        panel=method(C,'refreshDerPlayPanel')
        self.assertIn('derPlayPreviewPlaceholder.isHidden = displayedVideo',panel)
        self.assertIn('inlineVideoContainer.isHidden = !displayedVideo',panel)
        self.assertNotIn('inlineVideoShadow.isHidden = !displayedVideo',panel)

    def test_live_actual_dimensions_and_per_mode_memory(self):
        stable=method(C,'stableHomePreviewDimensions')
        self.assertIn('liveHomePreviewDimensions()',stable)
        self.assertIn('rememberHomePreviewDimensions(live)',stable)
        self.assertIn('rememberedHomePreviewDimensions()',stable)
        self.assertIn('planDisplay(for: targetScreen)',stable)
        self.assertIn('currentPreferenceScope',method(C,'homePreviewMemoryKey'))
        self.assertIn('outputMode.rawValue',method(C,'homePreviewMemoryKey'))
        live=method(C,'liveHomePreviewDimensions')
        self.assertIn('running, displayedVideo',live)
        self.assertIn('videoSurface.reportedVideoPresentationSize',live)
        self.assertIn('eligibleInlineCrop',live)

    def test_card_natural_height_drives_early_rotation_and_fixed_gap(self):
        policy=method(C,'homePreviewPresentation')
        self.assertIn('homeDashboardHost?.view.intrinsicContentSize.height',policy)
        self.assertIn('dashboardHeight - 16 - 32 - stackSpacing',policy)
        self.assertNotIn('scaledValue(for: 220',policy)
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)

    def test_touch_transform_is_preview_only_and_keeps_native_surface(self):
        body=method(C,'updateInlineSurfaceGeometry')
        self.assertIn('CGAffineTransform(rotationAngle: .pi / 2)',body)
        self.assertIn('videoSurface.transform = .identity',body)
        self.assertIn('videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor',body)
        surface=(Path(__file__).resolve().parents[2]/'App/H264Surface.swift').read_text()
        self.assertIn('touch.location(in: self)',surface)
        self.assertNotIn('rotationAngle',method(C,'configureDisplay'))

if __name__=='__main__': unittest.main(verbosity=2)
