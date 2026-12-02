"""R343: user-editable per-mode local composition settings."""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class LocalCompositionSettingsTests(unittest.TestCase):
    def test_local_editor_behavior(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / "geometry-editor-smoke"
            files = (
                "App/ModeRegionGeometry.swift",
                "App/CarPlayDisplayGeometry.swift",
                "App/CarPlayGeometrySession.swift",
                "App/CarPlayGeometryEditor.swift",
                "Tools/derplay/CarPlayGeometryEditorSmoke.swift",
            )
            subprocess.run(["swiftc", *(str(ROOT / name) for name in files), "-o", str(exe)], check=True)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
            self.assertIn("PASS 97 assertions", result.stdout)

    def test_settings_expose_separate_local_policy(self):
        source = (ROOT / "App/ReceiverViewController.swift").read_text()
        self.assertIn('SettingsSection("本地界面合成 · \\(scope)"', source)
        self.assertIn('"选择分屏布局"', source)
        self.assertIn('"编辑本地画布及分区尺寸"', source)
        self.assertIn("CarPlayGeometryEditor.replaceLocal", source)
        self.assertIn("store.read(scope) == saved", source)
        self.assertIn("self.connectionSettingsEditable", source)
        self.assertIn("definition.protocolPolicy", source)

    def test_wire_generation_remains_separate(self):
        source = (ROOT / "App/CarPlayInfo.swift").read_text()
        self.assertIn("CarPlayGeometryWire.safeFields(geometryDecision)", source)
        self.assertNotIn("localCandidate", source)
