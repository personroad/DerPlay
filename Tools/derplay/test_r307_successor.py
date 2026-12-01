"""Current OEM-only fullscreen exit contract; historical R307 replay is retired."""
import unittest
from test_glass_ui import CONTROLLER, method


class R307Tests(unittest.TestCase):
    def test_current_oem_only_zoom_contract(self):
        from r299_method_migration import check_oem_exit
        show = method(CONTROLLER, 'showFullscreen')
        self.assertIn('options.interactiveDismissShouldBegin = { _ in false }', show)
        self.assertIn('guard sessionHasVehicleButton else { return }', show)
        self.assertIn('controller.preferredTransition = .zoom(options: options)', show)
        self.assertNotIn('allowsNativeZoomDismissal', CONTROLLER)
        self.assertNotIn('fullscreenExitButton', CONTROLLER)
        check_oem_exit(self, CONTROLLER, method)
