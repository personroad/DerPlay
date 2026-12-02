"""N25 evidence boundary: network reachability is not a permanent vehicle identity."""
import unittest
from pathlib import Path
import candidate_lock
guard = candidate_lock.for_revision('R253')

ROOT = guard.ROOT


class NetworkIdentityBoundaryTests(unittest.TestCase):
    def test_profile_store_accepts_only_explicit_verified_peer_identity_or_user_grouping(self):
        source = (ROOT / 'DerPlay/Extensions/DeviceProfilePolicy.swift').read_text()
        key = source.split('static func key(scope: String, evidence: Evidence)', 1)[1].split('private static func valid', 1)[0]
        self.assertIn('case let .verifiedPeer(namespace, identifier)', key)
        self.assertIn('default: return nil', key)
        self.assertIn('case browserPage(UUID)', source)
        self.assertIn('case networkAddress(String)', source)
        self.assertIn('case screenGeometry(Int, Int)', source)

    def test_network_address_ssid_and_browser_uuid_are_not_peer_identity(self):
        source = (ROOT / 'DerPlay/Extensions/DeviceProfilePolicy.swift').read_text()
        self.assertIn('case browserPage(UUID)', source)
        self.assertIn('case networkAddress(String)', source)
        smoke = (ROOT / 'Tools/derplay/DeviceProfilePolicySmoke.swift').read_text()
        for token in ('.browserPage(UUID())', '.networkAddress("192.168.1.1")', '.screenGeometry(0, 720)', '.unavailable'):
            self.assertIn(token, smoke)

    def test_carplay_control_discovery_does_not_claim_a_vehicle_identity(self):
        source = (ROOT / 'App/CarPlayControlBrowser.swift').read_text()
        self.assertIn('_carplay-ctrl._tcp', source)
        self.assertIn('result.endpoint', source)
        self.assertNotIn('DeviceProfilePolicy', source)
        self.assertNotIn('verifiedPeer', source)

    def test_native_receiver_session_ids_are_local_session_tokens(self):
        source = (ROOT / 'App/NativeReceiver.swift').read_text()
        self.assertIn('connections: [UUID: NWConnection]', source)
        self.assertIn('let id = UUID()', source)
        self.assertNotIn('verifiedPeer', source)

    def test_tds_discovery_identity_is_scoped_to_tds_carkit_peer(self):
        source = (ROOT / 'App/CarPlayControlBrowser.swift').read_text()
        self.assertIn('txt["app"] == Data("TDSCarKit".utf8)', source)
        self.assertIn('txt["deviceid"]', source)
        self.assertIn('final class TDSCarKitReceiverBrowser', source)
        self.assertNotIn('onTargets =', source)

    def test_no_network_identity_is_used_to_auto_connect_or_restore_profiles(self):
        page = (ROOT / 'App/NetworkInspectionPage.swift').read_text()
        self.assertNotIn('joinConfiguredWiFi', page)
        self.assertNotIn('toggleReceiver', page)
        self.assertNotIn('restartCarPlay', page)
        self.assertIn('仅比较已保存的 Wi-Fi 名称，不代表已确认车机身份', page)


if __name__ == '__main__':
    unittest.main(verbosity=2)
