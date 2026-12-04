"""Source integration checks for exactly-once TCP terminal notification."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "App/MediaSockets.swift").read_text().split("final class MediaTCPConnection {", 1)[1].split("final class MediaTiming", 1)[0]

class MediaCloseTests(unittest.TestCase):
    def test_terminal_paths_share_finish(self):
        self.assertIn("catch { self.finish(); return }", SOURCE)
        self.assertIn("if done || error != 0 { self.finish() }", SOURCE)
        self.assertIn("if error != 0 { self.finish() }", SOURCE)
        self.assertNotIn("self.onClose?()", SOURCE)

    def test_stop_precedes_callback_and_clears_handlers(self):
        self.assertIn("guard !stopped else { return }\n        let notify = onClose\n        stop()\n        notify?()", SOURCE)
        self.assertIn("stopped = true\n        onBytes = nil\n        onClose = nil\n        io.close", SOURCE)

    def test_write_cancellation_and_hid_confirmation(self):
        self.assertEqual(SOURCE.count("guard let self, !self.stopped else { return }"), 2)
        self.assertIn("if error == 0, remaining == nil || remaining?.isEmpty == true, !self.stopped { onWritten?() }", SOURCE)

if __name__ == "__main__":
    unittest.main()
