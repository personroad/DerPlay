"""Execute the actual Swift home sizing policy; source guards for UIKit integration."""
import subprocess, tempfile, unittest
from pathlib import Path
from test_glass_ui import CONTROLLER, method

ROOT = Path(__file__).resolve().parents[2]

class HomePreviewPolicyTests(unittest.TestCase):
    def test_actual_swift_presentation_policy(self):
        start = CONTROLLER.index('    private static func homePreviewPresentation(width: CGFloat,')
        end = CONTROLLER.index('    private func homePreviewPresentation(width: Int,', start)
        policy = CONTROLLER[start:end].replace('private static func', 'static func', 1)
        code = 'import Foundation\nenum Policy {\n' + policy + '}\n' + '''
var checks = 0
func check(_ condition: Bool) { precondition(condition); checks += 1 }
func p(_ w: CGFloat, _ h: CGFloat, _ col: CGFloat, _ available: CGFloat?) -> (ratio: CGFloat, rotated: Bool, rowAspect: CGFloat) {
    Policy.homePreviewPresentation(width:w,height:h,columnWidth:col,availableHeight:available)
}
for col: CGFloat in [288,343,358,370,398,720] {
    for ratio: CGFloat in [0.4,9.0/16,0.75,0.95,1,4.0/3,16.0/9,21.0/9] {
        let natural = col / ratio
        for available: CGFloat? in [nil, -20, 0, 100, natural-1, natural, natural+1, 1200] {
            let result = p(1000*ratio,1000,col,available)
            let expected = ratio < 1 ? min(natural,max(0,available ?? natural)) : natural
            let height = col * result.rowAspect
            let width = height * result.ratio
            check(!result.rotated)
            check(abs(result.ratio-ratio)<0.000001)
            check(abs(height-expected)<0.000001)
            check(abs(width-min(col,expected*ratio))<0.000001)
            check(width <= col+0.000001)
        }
    }
}
print("R428 production sizing policy: \\(checks) assertions passed")
'''
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)/'main.swift'; src.write_text(code)
            out = Path(tmp)/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(src),'-o',str(out)],check=True,timeout=60)
            subprocess.run([str(out)],check=True,timeout=15)
    def test_fixed_width_live_and_waiting_rows(self):
        self.assertIn('stack.axis = .vertical; stack.alignment = .fill; stack.distribution = .fill', CONTROLLER)
        self.assertIn('dashboardHost.view.widthAnchor.constraint(equalTo: stack.widthAnchor)', CONTROLLER)
        self.assertIn('playbackHomeSlot.widthAnchor.constraint(equalTo: stack.widthAnchor)', CONTROLLER)
        self.assertIn('playbackHomeSlot.heightAnchor.constraint(equalToConstant: 80)', CONTROLLER)
        self.assertIn('let outer = row.isEmpty ? .zero : CGRect(x: row.midX - pictureWidth / 2,',method(CONTROLLER,'layoutPersistentVideoCard'))
        self.assertIn('placeholderPicture.widthAnchor.constraint(equalTo: placeholderPicture.heightAnchor,',method(CONTROLLER,'configureDerPlayPreview'))
        self.assertIn('placeholderPictureWidth',CONTROLLER)
    def test_rechecks_space_without_using_dynamic_dashboard_height(self):
        self.assertIn('scroll.bounds.height - reserve - 16 - 32 - 24', CONTROLLER)
        self.assertIn('scaledValue(for: 220, compatibleWith: traitCollection)', CONTROLLER)
        self.assertIn('host.onSizeChanged = { [weak self] in self?.scheduleHomeDashboardLayout(); self?.scheduleHomePreviewSpaceRecheck() }',CONTROLLER)
        self.assertIn('homePreviewRecheckPending', method(CONTROLLER,'scheduleHomePreviewSpaceRecheck'))
    def test_rotation_is_preview_only_and_native_touch_coordinates(self):
        body=method(CONTROLLER,'updateInlineSurfaceGeometry')
        for token in ('guard !rootFullscreenMounted else { return }', 'videoSurface.superview === inlineVideoContainer else { return }', 'if presentation.rotated {', 'videoSurface.transform = CGAffineTransform(rotationAngle: .pi / 2)', 'videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor', 'videoSurface.heightAnchor.constraint(equalTo: inlineVideoContainer.widthAnchor'):
            self.assertIn(token,body)
        self.assertIn('videoSurface.transform = .identity',method(CONTROLLER,'installFullscreenSurface'))
        surface=(ROOT/'App/H264Surface.swift').read_text()
        self.assertIn('touch.location(in: self)',surface)
        self.assertIn('viewport.contains(touch.location(in: parent))',surface)
        self.assertNotIn('rotationAngle',method(CONTROLLER,'configureDisplay'))
    def test_animation_locks_touch_until_latest_completion(self):
        body=method(CONTROLLER,'updateVideoAspect')
        self.assertIn('homePreviewAnimationID = animate ? animationID : nil',body)
        self.assertIn('self.homePreviewAnimationID == animationID',body)
        self.assertIn('self.homePreviewAnimationID = nil',body)
        self.assertIn('self.refreshInlineInteraction()',body)
        self.assertIn('&& homePreviewAnimationID == nil',method(CONTROLLER,'refreshInlineInteraction'))

if __name__=='__main__': unittest.main(verbosity=2)
