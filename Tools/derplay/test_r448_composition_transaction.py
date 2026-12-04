"""Exercise production pane placement and preserve UIKit-only transaction wiring.
Actual UIKit layout, rendering and touch behavior still require iOS validation.
"""
from pathlib import Path
import subprocess, tempfile, unittest
from test_glass_ui import CONTROLLER as C, method
ROOT = Path(__file__).resolve().parents[2]
B = (ROOT/'App/BMSOverlay.swift').read_text()
M = (ROOT/'App/CarPlayCardMount.swift').read_text()

class CompositionTransactionR448(unittest.TestCase):
    def test_real_swift_placement(self):
        # Compile the actual production geometry/placement, not a duplicate model.
        main = r'''import Foundation
        #if canImport(CoreGraphics)
        import CoreGraphics
        #endif
        typealias S = CarPlayGeometrySession
        typealias R = CarPlayDisplayGeometry.Rect
        typealias P = CarPlayPaneProjection
        typealias T = CarPlayPanePlacement
        var count = 0
        func check(_ ok: @autoclosure () -> Bool) { count += 1; precondition(ok(), "placement assertion \(count)") }
        for display in [R(x:0,y:0,width:1200,height:600), R(x:0,y:0,width:2400,height:1200), R(x:0,y:0,width:1920,height:1080)] {
            let usable = R(x:60,y:24,width:display.width-120,height:display.height-48)
            for scale: CGFloat in [1,2,3] {
                let bounds = CGRect(x:0,y:0,width:CGFloat(display.width)/scale,height:CGFloat(display.height)/scale)
                let projection = P(display:display,bounds:bounds,scale:scale,pixelTolerance:2)!
                let safe = projection.frame(usable)!
                for layout in [S.G.Layout.localLeft,.localRight,.localTop,.localBottom] {
                    for interaction in [S.BatterySplitInteraction.readOnly,.details,.readOnlyWithStatus,.detailsWithStatus] {
                        let plan = S.batterySplitPlan(display:display,usable:usable,layout:layout,localPixels:180,interaction:interaction,minimumPixels:Int(44*scale))!
                        func place(_ plan: S.LayerPlan, _ viewport: CGRect = bounds, _ safety: CGRect = bounds,
                                   preset: Bool = true, enabled: Bool = true) -> T? {
                            T.make(plan:plan,projection:projection,videoViewport:viewport,safe:safety,preset:preset,batteryEnabled:enabled)
                        }
                        let placed = place(plan)!
                        check(placed.touchPlan == plan)
                        check(placed.adaptiveBMS)
                        check(placed.main == projection.frame(plan.backToFront[0].region)!)
                        check(placed.battery == projection.frame(plan.backToFront[1].region)!)
                        check(placed.status == plan.backToFront.dropFirst(2).first.flatMap { projection.frame($0.region) })
                        check((placed.status != nil) == interaction.includesStatus)
                        check(placed.main.intersection(placed.battery).isEmpty)
                        check(place(plan,safe,safe) != nil)
                        check(place(plan,enabled:false) == nil)
                        check((place(plan,preset:false) != nil) == !interaction.includesStatus)
                        check((place(plan,preset:false,enabled:false) != nil) == (interaction == .readOnly))
                        check(place(plan,.zero,safe) == nil)
                        check(place(plan,bounds,.zero) == nil)
                        check(place(plan,bounds,CGRect(x:-1,y:0,width:bounds.width+1,height:bounds.height)) == nil)
                        check(place(plan,CGRect(x:bounds.maxX,y:0,width:-bounds.width,height:bounds.height),safe) == nil)
                        check(place(plan,CGRect(x:0,y:0,width:CGFloat.nan,height:bounds.height),safe) == nil)
                        check(place(plan,bounds,CGRect(x:0,y:0,width:CGFloat.infinity,height:bounds.height)) == nil)
                        // Clip one point off the main or battery: do not silently shrink or infer replacement panes.
                        check(place(plan,placed.main.insetBy(dx:1,dy:1),bounds) == nil)
                        check(place(plan,bounds,placed.battery.insetBy(dx:1,dy:1)) == nil)
                        if let status = placed.status {
                            check(status.intersection(placed.main).isEmpty && status.intersection(placed.battery).isEmpty)
                            check(place(plan,bounds,placed.battery) == nil)
                        }
                        // Malformed/directly supplied plans must fail even before indexing entries.
                        check(place(.init(display:display,backToFront:[])) == nil)
                        check(place(.init(display:display,backToFront:Array(plan.backToFront.reversed()))) == nil)
                        check(place(.init(display:R(x:0,y:0,width:display.width-1,height:display.height),backToFront:plan.backToFront)) == nil)
                        var malformed = plan.backToFront
                        malformed[1] = .init(content:.batteryBMS,region:plan.backToFront[0].region,layer:.init(z:1,touch:.receive))
                        check(place(.init(display:display,backToFront:malformed)) == nil)
                        malformed = plan.backToFront
                        malformed[1] = .init(content:.batteryBMS,region:plan.backToFront[1].region,layer:.init(z:1,touch:.block))
                        check(place(.init(display:display,backToFront:malformed)) == nil)
                    }
                }
            }
        }
        // Explicit non-preset interactive BMS must still meet the 44pt minimum.
        let display = R(x:0,y:0,width:900,height:600)
        let bounds = CGRect(x:0,y:0,width:300,height:200)
        let projection = P(display:display,bounds:bounds,scale:3,pixelTolerance:2)!
        for width in [131,132,133] {
            let plan = S.batterySplitPlan(display:display,usable:display,layout:.localRight,localPixels:width,interaction:.details,minimumPixels:1)!
            check((T.make(plan:plan,projection:projection,videoViewport:bounds,safe:bounds,preset:false,batteryEnabled:true) != nil) == (width >= 132))
        }
        print("R448 composition transaction PASS: \(count) assertions")
        '''
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            # Production model uses Foundation and explicit CoreGraphics on Apple platforms.
            projection=M.split('/// Read-only overlay candidate:',1)[0]
            placement=M.split('/// A validated local composition transaction.',1)[1].split('#if canImport(UIKit)',1)[0]
            (p/'Placement.swift').write_text('#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'+projection+'\n/// A validated local composition transaction.'+placement)
            (p/'main.swift').write_text(main)
            exe=p/'smoke'
            subprocess.run(['swiftc','-swift-version','5',*(str(ROOT/'App'/f) for f in ['ModeRegionGeometry.swift','CarPlayDisplayGeometry.swift','CarPlayGeometrySession.swift']),str(p/'Placement.swift'),str(p/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            result=subprocess.run([str(exe)],capture_output=True,text=True,check=True,timeout=30)
            print(result.stdout.strip()); self.assertIn('R448 composition transaction PASS: 3603 assertions',result.stdout)

    def test_commit_releases_before_surface_mutation(self):
        body=method(C,'updateFullscreenSurfaceGeometry')
        tokens=['let frames = partialStartup ? nil : livePaneFrames(in: container)','let constants: [CGFloat]','let changed = zip(fullscreenSurfaceConstraints, constants)','if changed { videoSurface.releaseAllTouches() }','videoSurface.setLiveTouchPlan(frames.touchPlan)','antBMS.placeLiveCard(in: container, frame: frames.battery, adaptive: frames.adaptiveBMS)','antBMS.placeLiveStatus(in: container, frame: frames.status)','guard force || changed else { return }','constraint.constant = value']
        pos=[body.index(x) for x in tokens]
        self.assertEqual(pos,sorted(pos))
        self.assertIn('restoreLivePanePlacement()',body)
        self.assertIn('CarPlayPanePlacement.make(plan: candidate, projection: projection',method(C,'livePaneFrames'))
        self.assertIn('CarPlayGeometrySession.liveCardSurfacePlan(plan, actualDisplay: projection.display)',M)
        self.assertIn('guard preset, let frame = projection.frame(warning.region), safe.contains(frame)',M)

    def test_bms_status_differential_update_and_alarm(self):
        place=B.split('func placeStatus(',1)[1].split('private func refreshStatusPanel()',1)[0]
        refresh=B.split('private func refreshStatusPanel()',1)[1].split('private var localRows',1)[0]
        self.assertIn('if statusLabel.frame != frame { statusLabel.frame = frame }',place)
        self.assertIn('if statusLabel.superview !== container',place)
        self.assertNotIn('numberOfLines',place)
        self.assertIn('label.isUserInteractionEnabled = false',B)
        self.assertIn('label.accessibilityTraits = .staticText',B)
        self.assertIn('guard statusAppearance != appearance else { return }',refresh)
        self.assertIn('panel: statusPanel',refresh)
        self.assertIn('enabled: statusEnabled',refresh)
        self.assertIn('opacity: cachedConfiguration?.background.opacity ?? 0',refresh)
        self.assertIn('fontSize: min(20, max(11, statusLabel.bounds.height / 5))',refresh)
        self.assertIn('appearance.panel.state == .reportedAlarm',refresh)
        self.assertIn('defer { refreshStatusPanel() }',B)
        self.assertIn('let alarmChanged = detailAlarm != (reading?.hasAlarm == true)',B)
        self.assertIn('if text != cachedText || cachedConfiguration?.background != configuration.background || alarmChanged',B)
        self.assertIn('if changed { onImage?(cachedImage, configuration) }',B)
        self.assertIn('if imageView.frame != frame { imageView.frame = frame }',B)

if __name__=='__main__': unittest.main()
