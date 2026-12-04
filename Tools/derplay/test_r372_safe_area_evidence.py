"""Run production geometry and cache policy on a Swift host; UIKit acceptance is separate."""
from pathlib import Path
import subprocess
import tempfile
import unittest
from test_r320_local_display_profile import method

ROOT = Path(__file__).resolve().parents[2]


class SafeAreaEvidenceTests(unittest.TestCase):
    def test_actual_geometry_and_cache_policy(self):
        controller = (ROOT / 'App/ReceiverViewController.swift').read_text()
        info = (ROOT / 'App/CarPlayInfo.swift').read_text()
        geometry = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
        # Keep the Apple file unchanged; only the temporary Linux fixture needs
        # conditional CoreGraphics import (Foundation supplies CGRect here).
        geometry = geometry.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif')
        with tempfile.TemporaryDirectory(prefix='r372-safe-area-') as d:
            p = Path(d)
            (p/'Geometry.swift').write_text(geometry)
            (p/'Evidence.swift').write_text('import Foundation\n' + controller[controller.index('struct LocalPhoneGeometryEvidence: Codable, Equatable {'):] + '\n' + info[info.index('struct LocalProtocolSafeArea: Equatable {'):])
            (p/'main.swift').write_text('''import Foundation
            typealias G = FullscreenSafeAreaGeometry
            typealias E = LocalPhoneGeometryEvidence
            var count = 0
            func check(_ value: @autoclosure () -> Bool, _ label: String) {
                precondition(value(), label); count += 1
            }
            check(G.matchesProtocolRaster(CGSize(width:1748,height:804),width:1748,height:804),"exact raster")
            check(!G.matchesProtocolRaster(nil,width:1748,height:804),"missing format")
            check(!G.matchesProtocolRaster(CGSize(width:874,height:402),width:1748,height:804),"same ratio different pixel coordinates")
            check(!G.matchesProtocolRaster(CGSize(width:1920,height:1080),width:1748,height:804),"different ratio")
            check(!G.matchesProtocolRaster(CGSize(width:804,height:1748),width:1748,height:804),"swapped axes")
            check(!G.matchesProtocolRaster(.zero,width:0,height:0),"invalid raster")
            check(!G.matchesProtocolRaster(CGSize(width:CGFloat.nan,height:804),width:1748,height:804),"invalid format size")
            let bounds = CGRect(x: 10, y: 20, width: 874, height: 402)
            let signature = E.ScreenSignature(logicalShortSide:402, logicalLongSide:874, nativeShortSide:1206, nativeLongSide:2622, scale:3, nativeScale:3, systemVersion:"fixture")
            let legacy = E(signature:signature, width:815, height:402, containerWidth:874, containerHeight:402)
            check(legacy.ratio(for:signature) != nil, "legacy ratio survives")
            check(legacy.protocolSafeArea(for:signature,rasterWidth:1748,rasterHeight:804) == nil, "missing insets are not zero")
            let cases: [(Double,Double,Double,Double)] = [
                (0,0,402,0),(401,0,1,0),(0,1,0,873),(0,874,0,0),
                (0,500,0,500),(0,1,403,0),(403,0,0,0),
                (-1,0,0,0),(0,-1,0,0),(0,0,-1,0),(0,0,0,-1),
                (.nan,0,0,0),(0,.infinity,0,0),(0,0,.nan,0),(0,0,0,.infinity),
                (Double.greatestFiniteMagnitude,0,Double.greatestFiniteMagnitude,0)]
            for (t,l,b,r) in cases {
                let i = G.Insets(top:t,left:l,bottom:b,right:r)
                check(G.plan(bounds:bounds,safeAreaInsets:i,orientation:.landscape) == nil,"reject impossible landscape measurement")
                check(G.plan(bounds:bounds,safeAreaInsets:i,orientation:.portrait) == nil,"reject impossible measurement before orientation policy")
                var corrupt = legacy
                corrupt.measuredInsets = .init(top:t,left:l,bottom:b,right:r)
                check(corrupt.ratio(for:signature) == nil,"invalid present inset cannot become fallback ratio")
                check(corrupt.protocolSafeArea(for:signature,rasterWidth:1748,rasterHeight:804) == nil,"invalid present inset cannot reach protocol")
                var valid = legacy; valid.measuredInsets = .init(top:0,left:59,bottom:21,right:21)
                check(valid.protocolSafeArea(for:signature,rasterWidth:1748,rasterHeight:804) != nil,"fresh valid measurement is independent of corrupt evidence")
            }
            check(G.plan(bounds:CGRect(x:0,y:0,width:-874,height:402),safeAreaInsets:.zero,orientation:.landscape) == nil,"negative raw width")
            check(G.plan(bounds:CGRect(x:0,y:0,width:874,height:-402),safeAreaInsets:.zero,orientation:.landscape) == nil,"negative raw height")
            for (t,l,b,r) in [(0.0,0.0,0.0,0.0),(0,59,21,21),(0,21,21,59),(0,59,21,59),(20,0,34,0)] {
                var e = legacy; e.measuredInsets = .init(top:t,left:l,bottom:b,right:r)
                check(G.plan(bounds:bounds,safeAreaInsets:.init(top:t,left:l,bottom:b,right:r),orientation:.landscape) != nil,"valid measurement retained")
                check(e.ratio(for:signature) != nil,"valid ratio retained")
                check(e.protocolSafeArea(for:signature,rasterWidth:1748,rasterHeight:804) != nil,"valid protocol area retained")
                let restored = try! JSONDecoder().decode(E.self,from:JSONEncoder().encode(e))
                check(restored == e,"cache roundtrip")
            }
            var valid = legacy; valid.measuredInsets = .init(top:0,left:59,bottom:21,right:21)
            var opposite = legacy; opposite.measuredInsets = .init(top:0,left:21,bottom:21,right:59)
            check(opposite.measuredInsets == .init(top:0,left:21,bottom:21,right:59),"directional measurement remains coherent")
            let area = opposite.protocolSafeArea(for:signature,rasterWidth:1748,rasterHeight:804)!
            check((118...119).contains(area.x) && area.width == 1748 - 2 * area.x && area.y == 0 && area.height == 804,"symmetric raster mapping conservatively rounded")
            let portrait = G.plan(bounds:CGRect(x:0,y:0,width:402,height:874),safeAreaInsets:.init(top:62,left:0,bottom:34,right:0),orientation:.portrait)!
            check(portrait.contentRect == CGRect(x:0,y:62,width:402,height:812),"valid portrait still preserves home indicator band")
            let left = G.plan(bounds:bounds,safeAreaInsets:.init(top:0,left:59,bottom:21,right:21),orientation:.landscape)!
            check(left.contentRect == CGRect(x:69,y:20,width:815,height:402),"valid landscape behavior and origin unchanged")
            print("R372 safe area evidence PASS: \\(count) assertions")
            ''')
            subprocess.run(['swiftc','-swift-version','5',str(p/'Geometry.swift'),str(p/'Evidence.swift'),str(p/'main.swift'),'-o',str(p/'smoke')], check=True)
            result = subprocess.run([str(p/'smoke')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('R372 safe area evidence PASS: 115 assertions',result.stdout)
            print(result.stdout.strip())

    def test_raster_evidence_is_used_by_fullscreen_and_rechecked_on_video(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        self.assertIn('var reportedVideoRaster: CGSize?', surface)
        self.assertIn('CMVideoFormatDescriptionGetDimensions(format)', surface)
        self.assertIn('var reportedVideoPresentationSize: CGSize?', surface)
        self.assertIn('CMVideoFormatDescriptionGetPresentationDimensions(format,', surface)
        self.assertIn('guard localFullCanvasActive, let liveDisplay,', source)
        self.assertIn('matchesProtocolRaster(videoSurface.reportedVideoRaster,', source)
        self.assertIn('let previousCanvasMatch = self.localFullCanvasRasterMatches', source)
        self.assertIn('if previousCanvasMatch != self.localFullCanvasRasterMatches {', source)
        self.assertIn('if localFullCanvasRasterMatches, let liveDisplay,', method(source, 'fullscreenVideoInsets'))

    def test_cache_gate_and_local_scope(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        prepare = method(source, 'prepareLocalDisplayGeometry')
        capture = method(source, 'captureLocalDisplayEvidence')
        self.assertIn('saved.signature == signature', prepare)
        self.assertIn('saved.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil', prepare)
        self.assertIn('saved.measurementDirection == UIInterfaceOrientation.landscapeLeft.rawValue', prepare)
        self.assertIn('guard evidence.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil', capture)
        self.assertIn('guard usesLocalPhoneGeometry', capture)
        self.assertIn('guard usesLocalPhoneAutoGeometry else { return .zero }', method(source,'fullscreenVideoInsets'))
