"""R257: a physical head-unit OEM click must not animate the iPhone preview."""
import json
import unittest
from pathlib import Path

import candidate_lock

guard = candidate_lock.for_revision('R257')

ROOT = Path(__file__).resolve().parents[2]
NATIVE = (ROOT / "App/NativeReceiver.swift").read_text(encoding="utf-8")
POLICY = (ROOT / "App/CarPlayVehicleButtonPolicy.swift").read_text(encoding="utf-8")
SMOKE = (ROOT / "Tools/derplay/CarPlayVehicleButtonSmoke.swift").read_text(encoding="utf-8")


class OEMSourceIsolationTests(unittest.TestCase):
    def test_only_a_recent_local_preview_touch_can_pair_requestui(self):
        self.assertIn('if source == "local" {', NATIVE)
        self.assertIn('self.localPreviewTouchInProgress = true', NATIVE)
        self.assertIn('else if self.localPreviewTouchInProgress', NATIVE)
        self.assertIn('self.lastLocalPreviewTouchUptime = ProcessInfo.processInfo.systemUptime', NATIVE)
        self.assertIn('CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(', NATIVE)
        self.assertIn('lastLocalPreviewTouchUptime = nil // one request per local tap', NATIVE)
        self.assertIn('remote/unpaired OEM requestUI ignored; iPhone preview unchanged', NATIVE)

    def test_requestui_must_belong_to_the_only_active_media_session(self):
        self.assertIn('let activeMediaSessions = sessions.values.filter { $0.media != nil }', NATIVE)
        self.assertIn('activeMediaSessions.count == 1', NATIVE)
        self.assertIn('activeMediaSessions.first === state', NATIVE)
        handler = NATIVE.split('case .vehicleButton:', 1)[1].split('case .parkedVideoPlayback:', 1)[0]
        self.assertLess(handler.index('guard pairedLocalTap'), handler.index('self.onCarUIRequested?()'))

    def test_correlation_window_rejects_absent_stale_and_future_touches(self):
        self.assertIn('maximumAge: TimeInterval = 1.5', POLICY)
        self.assertIn('now >= lastTouchUptime', POLICY)
        self.assertIn('now - lastTouchUptime <= maximumAge', POLICY)
        for token in [
            'completed local preview tap may be paired',
            'physical head-unit click has no local touch',
            'stale local touch cannot authorize a later remote click',
            'future timestamp cannot authorize requestUI',
        ]:
            self.assertIn(token, SMOKE)

    def test_correlation_marker_is_cleared_on_receiver_stop(self):
        self.assertIn('lastLocalPreviewTouchUptime = nil', NATIVE)
        self.assertIn('localPreviewTouchInProgress = false', NATIVE)
        self.assertIn('lastLocalPreviewTouchUptime = nil // one request per local tap', NATIVE)

    def test_current_source_inventory_replaces_r257_parent_hashes(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        for name in sorted(set(guard.LOCK['files']) - guard.PRIVATE_HANDOVER_PATHS):
            self.assertTrue((ROOT / name).is_file(), name)


if __name__ == '__main__':
    unittest.main(verbosity=2)
