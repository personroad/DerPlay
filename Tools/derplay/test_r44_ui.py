import unittest
from test_glass_ui import CONTROLLER, SETTINGS, method, ROOT
class R44UI(unittest.TestCase):
    def test_menu(self):
        s=method(CONTROLLER,'interconnectRows')
        tokens=['row("本机 CarPlay"','row(HeadUnitOutput.browser.title','row(HeadUnitOutput.airPlay.title','plannedRow("derplay.iccoa.direct"','items.append(row("百度 CarLife"','plannedRow("derplay.easyconnection"']
        self.assertEqual([s.index(t) for t in tokens],sorted(s.index(t) for t in tokens))
        self.assertNotIn('SettingsSection("开发中"',s)
    def test_about(self):
        s=method(CONTROLLER,'aboutLinks'); tokens=['检查更新']; self.assertEqual([s.index(t) for t in tokens],sorted(s.index(t) for t in tokens)); self.assertNotIn('GitHub 项目',s); self.assertNotIn('版本记录',s); self.assertNotIn('使用说明',s)
        s=method(CONTROLLER,'aboutPage'); self.assertIn('centered: true',s); self.assertIn('AGPL-3.0',s); self.assertNotIn('关注上游作者',s); self.assertNotIn('支持上游作者',s)
    def test_local_geometry(self):
        # R426 permits a local-only quarter turn on portrait overflow.
        s=method(CONTROLLER,'updateInlineSurfaceGeometry')
        self.assertIn('if presentation.rotated {',s)
        self.assertIn('CGAffineTransform(rotationAngle: .pi / 2)',s)
        self.assertIn('videoSurface.transform = .identity',s)
        self.assertIn('releaseAllTouches()',s)
        self.assertIn('videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor',s)
        for edge in ('leading','trailing','top','bottom'):
            self.assertIn(f'videoSurface.{edge}Anchor.constraint(equalTo: inlineVideoContainer.{edge}Anchor)',s)
        show=method(CONTROLLER,'showFullscreen')
        self.assertIn('NativeVideoFullscreenController(orientationMask: mask)',show)
        self.assertIn('present(controller, animated: true)',show)
        self.assertIn('interfaceOrientations: .portrait',method(CONTROLLER,'dismissNativeFullscreen'))
        self.assertIn('topViewController?.supportedInterfaceOrientations',(ROOT/'App/AppDelegate.swift').read_text())
