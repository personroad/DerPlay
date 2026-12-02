"""R380: keep encoded protocol raster separate from CoreMedia display geometry."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class PresentationGeometryTests(unittest.TestCase):
    def test_coremedia_presentation_size_is_reported_separately(self):
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        raster = surface.split('var reportedVideoRaster: CGSize?', 1)[1].split('\n    }', 1)[0]
        presentation = surface.split('var reportedVideoPresentationSize: CGSize?', 1)[1].split('\n    }', 1)[0]
        self.assertIn('CMVideoFormatDescriptionGetDimensions(format)', raster)
        self.assertIn('CMVideoFormatDescriptionGetPresentationDimensions(format,', presentation)
        self.assertIn('usePixelAspectRatio: true', presentation)
        self.assertIn('useCleanAperture: true', presentation)
        self.assertIn('size.width.isFinite', presentation)
        self.assertIn('size.height.isFinite', presentation)

    def test_touch_mapping_uses_displayed_picture_geometry(self):
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        normalized = surface.split('private func normalized(_ touch: UITouch)', 1)[1].split('\n    }', 1)[0]
        self.assertIn('let presentationSize = reportedVideoPresentationSize', normalized)
        self.assertIn('videoSize: presentationSize', normalized)
        self.assertNotIn('CMVideoFormatDescriptionGetDimensions', normalized)

    def test_live_pane_mapping_uses_aspect_fit_presentation_rectangle(self):
        session = (ROOT / 'App/CarPlayGeometrySession.swift').read_text()
        mapping = session.split('struct LiveTouchMapping: Equatable {', 1)[1].split('\n    }\n    /// First live compositor', 1)[0]
        self.assertIn('videoSize: CGSize', mapping)
        self.assertIn('aspectFitRect(videoSize: videoSize, in: bounds)', mapping)
        self.assertNotIn('let x = (point.x - bounds.minX) / bounds.width', mapping)
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        for call in ('mapping.pixel(point: touch.location(in: self), videoSize: presentationSize, bounds: bounds, clamp: false)',
                     'mapping.pixel(point: touch.location(in: self), videoSize: presentationSize, bounds: bounds, clamp: true)'):
            self.assertIn(call, surface)

    def test_full_canvas_requires_protocol_raster_and_presentation_aspect(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        body = source.split('private var localFullCanvasRasterMatches: Bool {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('matchesProtocolRaster(videoSurface.reportedVideoRaster', body)
        self.assertIn('matchesCanvasAspect(videoSurface.reportedVideoPresentationSize', body)
        self.assertIn('if previousCanvasMatch != self.localFullCanvasRasterMatches {', source)

    def test_production_aspect_policy_and_hid_mapping(self):
        geometry = (ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text()
        with tempfile.TemporaryDirectory(prefix='r380-presentation-') as tmp:
            base = Path(tmp)
            portable = geometry.replace('import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif')
            (base / 'Geometry.swift').write_text(portable)
            (base / 'main.swift').write_text(r'''import Foundation
            typealias G = FullscreenSafeAreaGeometry
            var count = 0
            func check(_ value: @autoclosure () -> Bool, _ label: String) {
                precondition(value(), label); count += 1
            }
            // Encoded raster can be 1440x1080 while CoreMedia presentation dimensions
            // become 1920x1080 after a 4:3 pixel-aspect ratio is applied.
            let anamorphicRaster = CGSize(width: 1440, height: 1080)
            let presentation = CGSize(width: 1920, height: 1080)
            check(G.matchesProtocolRaster(anamorphicRaster, width: 1440, height: 1080), "protocol raster identity remains encoded pixels")
            check(!G.matchesCanvasAspect(anamorphicRaster, width: 1920, height: 1080), "raw raster ratio is not mistaken for display ratio")
            check(G.matchesCanvasAspect(presentation, width: 1920, height: 1080), "CoreMedia presentation ratio matches canvas")
            check(!G.matchesCanvasAspect(CGSize(width: 1440, height: 1080), width: 1920, height: 1080), "4:3 presentation does not fill 16:9 canvas")
            check(!G.matchesCanvasAspect(nil, width: 1920, height: 1080), "missing presentation geometry rejected")
            check(!G.matchesCanvasAspect(.zero, width: 1920, height: 1080), "zero presentation geometry rejected")
            check(!G.matchesCanvasAspect(CGSize(width: CGFloat.nan, height: 1080), width: 1920, height: 1080), "non-finite presentation rejected")
            check(!G.matchesCanvasAspect(presentation, width: 0, height: 1080), "invalid canvas rejected")
            check(!G.matchesCanvasAspect(presentation, width: 1920, height: 1080, relativeTolerance: CGFloat.nan), "non-finite tolerance rejected")
            check(!G.matchesCanvasAspect(presentation, width: 1920, height: 1080, relativeTolerance: 0.02), "excessive tolerance rejected")
            let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
            let fit = G.aspectFitRect(videoSize: presentation, in: bounds)!
            check(abs(fit.width - 800) < 0.001 && abs(fit.height - 450) < 0.001 && abs(fit.minY - 75) < 0.001, "aspect fit uses presentation ratio")
            let center = G.normalizedTouch(CGPoint(x: 400, y: 300), videoSize: presentation, in: bounds)!
            check(abs(center.x - 0.5) < 0.001 && abs(center.y - 0.5) < 0.001, "center touch maps to displayed picture")
            let letterbox = G.normalizedTouch(CGPoint(x: 400, y: 0), videoSize: presentation, in: bounds)!
            check(letterbox.y == 0, "letterbox touch retains edge clamp")
            print("R380 presentation geometry PASS: \(count) assertions")
            ''')
            exe = base / 'smoke'
            subprocess.run(['swiftc', '-swift-version', '5', str(base / 'Geometry.swift'), str(base / 'main.swift'), '-o', str(exe)], check=True, timeout=90)
            result = subprocess.run([str(exe)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('R380 presentation geometry PASS: 13 assertions', result.stdout)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main(verbosity=2)
