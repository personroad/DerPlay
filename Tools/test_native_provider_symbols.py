#!/usr/bin/env python3
"""Replay the substitution form emitted by Apple Xcode 26.6 in Build136."""
from pathlib import Path
import tempfile
import unittest
from verify_native_provider_symbols import verify

FACTORY = '000000000000426c T _$s19CarWithinNativeUnit0aB13ProviderEntryO4make5queue4name8deviceID4port13discoveryType12audioEnabled5width6height6maxFPS4hevc9codecName20tracksOpeningPicture14useUptimeClock0G4Info07DerPlayC8Boundary24ReceiverProjectionSourceCSo012OS_dispatch_H0C_S2Ss6UInt16VSSSbS3iSbSSS2b10Foundation4DataV4body_SS16geometryEvidencetyKctFZ\n'
METADATA = '00000000000043dc T _$s19CarWithinNativeUnit0aB13ProviderEntryOMa\n'
OTHER = '0000000000001000 T _tds_car_kit_aes_ctr\n'


class SymbolGateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app, self.shared, self.provider = (Path(self.temp.name) / name for name in ('app.txt', 'shared.txt', 'provider.txt'))
        self.app.write_text(OTHER)
        self.shared.write_text(OTHER)
        self.provider.write_text(FACTORY + METADATA)

    def test_real_mangled_factory(self):
        self.assertNotIn('CarWithinProviderEntry', FACTORY)
        verify(self.app, self.shared, self.provider)

    def test_metadata_without_factory_rejected(self):
        self.provider.write_text(METADATA)
        with self.assertRaisesRegex(ValueError, 'Missing exported'):
            verify(self.app, self.shared, self.provider)

    def test_duplicate_in_app_rejected(self):
        self.app.write_text(FACTORY)
        with self.assertRaisesRegex(ValueError, 'duplicated'):
            verify(self.app, self.shared, self.provider)

    def test_duplicate_in_shared_rejected_even_absent(self):
        self.shared.write_text(METADATA)
        with self.assertRaisesRegex(ValueError, 'duplicated'):
            verify(self.app, self.shared)

    def test_absent(self):
        verify(self.app, self.shared)

    def test_non_exported_factory_rejected(self):
        self.provider.write_text(FACTORY.replace(' T ', ' t '))
        with self.assertRaisesRegex(ValueError, 'Missing exported'):
            verify(self.app, self.shared, self.provider)


if __name__ == '__main__':
    unittest.main(verbosity=2)
