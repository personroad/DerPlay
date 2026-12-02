"""R387: geometry refresh is not conditional on full-canvas eligibility alone."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]

class FullscreenFormatRefreshTests(unittest.TestCase):
    def test_video_callback_tracks_format_and_first_display(self):
        source = (ROOT / 'App/ReceiverViewController.swift').read_text()
        body = source.split('receiver.onVideo = {', 1)[1].split('antBMS.onLog =', 1)[0]
        enqueue = body.index('try self.videoSurface.enqueue')
        for snapshot in ('let previousRaster = self.videoSurface.reportedVideoRaster',
                         'let previousPresentation = self.videoSurface.reportedVideoPresentationSize',
                         'let previouslyDisplayed = self.displayedVideo'):
            self.assertLess(body.index(snapshot), enqueue)
        refresh = body.split('defer {', 1)[1].split('            do {', 1)[0]
        for condition in ('previousCanvasMatch != self.localFullCanvasRasterMatches',
                          'previousRaster != self.videoSurface.reportedVideoRaster',
                          'previousPresentation != self.videoSurface.reportedVideoPresentationSize',
                          'previouslyDisplayed != self.displayedVideo'):
            self.assertIn(condition, refresh)
        self.assertIn('} else if previousRaster', refresh)
        self.assertEqual(refresh.count('self.updateFullscreenSurfaceGeometry()'), 2)

if __name__ == '__main__':
    unittest.main(verbosity=2)
