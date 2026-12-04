"""Device geometry collection and output-mode isolation."""
import json, unittest
from current_source_integrity import ROOT, verify
from current_swift_method import method

class R322Tests(unittest.TestCase):
    def test_current_inventory(self):
        self.assertEqual(verify(ROOT, json.loads((ROOT/'DerPlay/R337-current-source.json').read_text())), [])

    def test_device_facts_independent_of_output_mode(self):
        src=(ROOT/'App/ReceiverViewController.swift').read_text()
        layout=method(src,'viewDidLayoutSubviews')
        self.assertIn('if UIDevice.current.userInterfaceIdiom == .phone, let scene',layout)
        self.assertNotIn('usesLocalPhoneGeometry',layout)
        self.assertIn('prepareLocalDisplayGeometry(for: scene)',layout)
        capture=method(src,'captureLocalDisplayEvidence')
        self.assertIn('guard usesLocalPhoneGeometry',capture)
        self.assertIn('scene.interfaceOrientation.isLandscape',capture)

    def test_protocol_rectangle_reset_before_local_configuration(self):
        src=(ROOT/'App/ReceiverViewController.swift').read_text()
        config=method(src,'configureStartupGeometry')
        self.assertLess(config.index('config.localProtocolSafeArea = nil'),config.index('if usesLocalPhoneAutoGeometry, plan.localSafeAreaUsed'))
        self.assertIn('config.localProtocolSafeArea = localDisplayEvidence?.protocolSafeArea',config)
        history=method(src,'browserHistoricalRatio')
        self.assertIn('videoOutputSwitch.isOn',history)
