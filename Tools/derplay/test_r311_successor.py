"""Modern submission routing, exact source lineage; not Apple SDK or display evidence."""
import json, unittest
from r311_successor import ROOT, SCOPE, digest, recover_r311 as recover_current
from r312_successor import recover_current as recover_r312
from test_glass_ui import method

class ModernSubmissionTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_modern_submission_only_and_legacy_fallback(self):
        source=(ROOT/'App/H264Surface.swift').read_text()
        drain=method(source,'drain')
        for token in ('submissionRenderer.isReadyForMoreMediaData', 'submissionRenderer.enqueue(sample)', 'handoffTelemetry.recordSubmission('):
            self.assertIn(token,drain)
        renderer=source.split('private var submissionRenderer:',1)[1].split('var pictureInPictureLayer',1)[0]
        self.assertIn('if #available(iOS 17.0, *)',renderer)
        self.assertIn('return display.sampleBufferRenderer',renderer)
        self.assertIn('return display',renderer)
        self.assertNotIn('AVSampleBufferDisplayLayer()',source)
