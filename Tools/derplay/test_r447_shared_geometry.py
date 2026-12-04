"""R447: execute shared pixel projection; guard native guide, atomic exit, touches and route wiring.
UIKit/AVKit/AVAudioSession behavior still requires Apple SDK and device tests.
"""
from pathlib import Path
import subprocess, tempfile, unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method
ROOT = Path(__file__).resolve().parents[2]
M = (ROOT/'App/CarPlayCardMount.swift').read_text()
S = (ROOT/'App/H264Surface.swift').read_text()
A = (ROOT/'App/CarPlayAudio.swift').read_text()

class SharedGeometryR447(unittest.TestCase):
    def test_projection_real_swift(self):
        # Compile the actual portable projection and actual region types.
        projection = M.split('/// Read-only overlay candidate:', 1)[0]
        main = r'''import Foundation
        #if canImport(CoreGraphics)
        import CoreGraphics
        #endif
        typealias R = CarPlayDisplayGeometry.Rect
        typealias P = CarPlayPaneProjection
        var count = 0
        func check(_ result: @autoclosure () -> Bool) { count += 1; precondition(result(), "projection assertion \(count)") }
        for display in [R(x:0,y:0,width:2622,height:1206), R(x:0,y:0,width:1206,height:2622), R(x:0,y:0,width:900,height:600)] {
            for scale: CGFloat in [1,2,3,4] {
                for rounding: CGFloat in [-1.5,-0.4,0,0.4,1.5] {
                    let bounds = CGRect(x:0,y:0,width:(CGFloat(display.width)+rounding)/scale,height:(CGFloat(display.height)-rounding)/scale)
                    let p = P(display:display,bounds:bounds,scale:scale,pixelTolerance:2)!
                    check(p.frame(display) == bounds)
                    check((P(display:display,bounds:bounds,scale:scale,pixelTolerance:0.5) != nil) == (abs(rounding) <= 0.5))
                    for x in [1,display.width/3,display.width-1] {
                        let left = p.frame(R(x:0,y:0,width:x,height:display.height))!
                        let right = p.frame(R(x:x,y:0,width:display.width-x,height:display.height))!
                        check(abs(left.maxX-right.minX)<0.00001)
                        check(abs(right.maxX-bounds.maxX)<0.00001)
                        check(left.minX==0 && abs(left.height-bounds.height)<0.00001)
                    }
                    for y in [1,display.height/3,display.height-1] {
                        let top = p.frame(R(x:0,y:0,width:display.width,height:y))!
                        let bottom = p.frame(R(x:0,y:y,width:display.width,height:display.height-y))!
                        check(abs(top.maxY-bottom.minY)<0.00001)
                        check(abs(bottom.maxY-bounds.maxY)<0.00001)
                        check(top.minY==0 && abs(top.width-bounds.width)<0.00001)
                    }
                    check(p.frame(R(x:-1,y:0,width:1,height:1)) == nil)
                    check(p.frame(R(x:display.width,y:0,width:1,height:1)) == nil)
                    check(p.frame(R(x:0,y:0,width:Int.max,height:1)) == nil)
                }
            }
        }
        let display = R(x:0,y:0,width:900,height:600)
        let bounds = CGRect(x:0,y:0,width:300,height:200)
        for scale:CGFloat in [0,-1,.infinity,.nan,2,4] { check(P(display:display,bounds:bounds,scale:scale,pixelTolerance:2) == nil) }
        for invalid in [CGRect.zero,CGRect(x:1,y:0,width:300,height:200),CGRect(x:0,y:0,width:301,height:200),CGRect(x:0,y:0,width:300,height:201)] {
            check(P(display:display,bounds:invalid,scale:3,pixelTolerance:2) == nil)
        }
        check(P(display:R(x:1,y:0,width:900,height:600),bounds:bounds,scale:3,pixelTolerance:2) == nil)
        check(P(display:display,bounds:bounds,scale:3,pixelTolerance:3) == nil)
        check(P(display:display,bounds:bounds,scale:3,pixelTolerance:CGFloat.nan) == nil)
        print("R447 shared projection PASS: \(count) assertions")
        '''
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p/'Projection.swift').write_text('#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n' + projection)
            (p/'main.swift').write_text(main)
            exe=p/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(ROOT/'App/ModeRegionGeometry.swift'),str(ROOT/'App/CarPlayDisplayGeometry.swift'),str(p/'Projection.swift'),str(p/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            result=subprocess.run([str(exe)],capture_output=True,text=True,check=True,timeout=30)
            print(result.stdout.strip()); self.assertIn('R447 shared projection PASS: 1393 assertions',result.stdout)
    def test_one_native_home_viewport(self):
        freeze=method(C,'freezeHomeViewport'); thaw=method(C,'thawHomeViewport')
        self.assertIn('homeViewportGuide.layoutFrame',freeze)
        self.assertEqual(freeze.count('homeViewportGuide.'),5)
        self.assertNotIn('child.frame',freeze)
        self.assertIn('NSLayoutConstraint.deactivate(homeViewportConstraints)',freeze)
        self.assertIn('NSLayoutConstraint.activate(homeViewportConstraints)',thaw)
        for token in ('homeVisualContainer.addLayoutGuide(homeViewportGuide)','homeViewportGuide.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)','homeViewportGuide.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)','derPlayTitle.topAnchor.constraint(equalTo: homeViewportGuide.topAnchor)','footer.bottomAnchor.constraint(equalTo: homeViewportGuide.bottomAnchor)','scroll.topAnchor.constraint(equalTo: derPlayTitle.bottomAnchor)','scroll.bottomAnchor.constraint(equalTo: footer.topAnchor)'):
            self.assertIn(token,C)
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertNotIn('homeDashboardHeightConstraint',C)
    def test_destination_commit_no_intermediate_fullscreen_layout(self):
        body=method(C,'unmountRootFullscreen').split('// Switch ownership',1)[1]
        tokens=['homeLayoutTransactionActive = true','videoSurface.releaseAllTouches()','videoSurface.isUserInteractionEnabled = false','fullscreenContainer = nil','rootFullscreenMounted = false','updateRootFullscreenChrome()','thawHomeViewport()','updateHomeDashboardColumnWidth()','homeDashboardHost?.view.invalidateIntrinsicContentSize()','restoreInlineVideoSurface(reconcileGeometry: false)','updateVideoAspect()','layoutPersistentVideoCard()']
        positions=[body.index(t) for t in tokens]
        self.assertEqual(positions,sorted(positions))
        self.assertIn('defer { homeLayoutTransactionActive = false }',body)
        self.assertIn('guard !committingRootHomeDestination else { return }',C)
        self.assertIn('!rootFullscreenMounted, !committingRootHomeDestination else { return }',C)
        self.assertIn('if reconcileGeometry { updateInlineSurfaceGeometry() }',method(C,'restoreInlineVideoSurface'))
    def test_shared_projection_preserves_safe_and_lifecycle_gates(self):
        live=method(C,'livePaneFrames'); refresh=method(C,'refreshLiveCards')
        placement=M.split('struct CarPlayPanePlacement {',1)[1].split('#if canImport(UIKit)',1)[0]
        self.assertIn('CarPlayPanePlacement.make(plan: candidate, projection: projection',live)
        self.assertIn('projection.frame(surfaces.main)',placement)
        self.assertIn('projection.frame(surfaces.battery)',placement)
        self.assertIn('safe.contains(battery)',placement)
        self.assertIn('projection.frame(warning.region), safe.contains(frame)',placement)
        self.assertIn('projection.pixelError <= 0.5',refresh)
        self.assertIn('projection.frame(entry.region).map { safe.contains($0) } == true',refresh)
        self.assertIn('antBMS.placeLiveStatus(in: container, frame: frames.status)',method(C,'updateFullscreenSurfaceGeometry'))
        self.assertIn('projection: frames.projection',method(C,'updateFullscreenSurfaceGeometry'))
        self.assertIn('plan.display == projection.display',M)
        self.assertIn('projection.pixelError <= 0.5',M)
        self.assertIn('host.bounds == projection.bounds',M)
        self.assertIn('pane.entry.layer.touch == .passthrough',M)
        self.assertIn('overlay.isUserInteractionEnabled = false',M)
        self.assertIn('overlay.subviews[index] !== view',M)
    def test_touch_capture_tracks_window_transform_and_presentation(self):
        capture=S.split('private func currentTouchCaptureGeometry()',1)[1].split('private var touchCaptureGeometryChanged:',1)[0]
        for token in ('ObjectIdentifier(window)','bounds.minX, y: bounds.minY','bounds.maxX, y: bounds.minY','bounds.minX, y: bounds.maxY','to: window','reportedVideoPresentationSize','bounds: bounds, presentation: presentation'):
            self.assertIn(token,capture)
        for name in ('layoutSubviews','touchesBegan','touchesMoved','touchesEnded','touchesCancelled'):
            body=S.split('override func '+name+'(',1)[1].split('\n    }',1)[0]
            self.assertIn('touchCaptureGeometryChanged',body)
            self.assertIn('releaseAllTouches()',body)
        self.assertIn('touchCaptureGeometry = capture',S)
        self.assertIn('touchCaptureGeometry = nil',S)
        self.assertIn('fingers.removeAll(); onTouches?([])',S)
        self.assertIn('if fingers.isEmpty { touchCaptureGeometry = nil }',S)
        self.assertNotIn('touchCaptureBounds',S)
    def test_native_route_observation_not_route_forcing(self):
        self.assertIn('SystemAudioRouteObservation(outputs: outputs).rememberablePreference',method(C,'observedAudioPreference'))
        observer=A.split('struct SystemAudioRouteObservation {',1)[1].split('#endif',1)[0]
        for token in ('.builtInSpeaker','.builtInReceiver','.headphones','.bluetoothA2DP','.bluetoothHFP','.bluetoothLE','port.portType == .carAudio','port.portType == .airPlay','outputs.count == 1'):
            self.assertIn(token,observer)
        self.assertIn('SystemAudioRouteObservation(outputs: outputs).isPhysical',A)
        self.assertIn('SystemAudioRouteObservation(outputs: outputs).signature',A)
        self.assertIn('handleOutputRouteChange(observedOutputs: outputs)',A)
        self.assertIn('let outputs = observedOutputs ?? AVAudioSession.sharedInstance().currentRoute.outputs',A)
        for term in ('setCategory(', 'setActive(', 'overrideOutputAudioPort(', 'setPreferredInput('):
            self.assertNotIn(term,observer)

if __name__=='__main__': unittest.main()
