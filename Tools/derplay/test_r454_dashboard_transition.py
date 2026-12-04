"""Source integration checks; native interpolation still requires iOS acceptance."""
import unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method

class DashboardTransitionR454(unittest.TestCase):
    def test_card_content_has_explicit_swiftui_transaction(self):
        body=method(C,'refreshDashboardStatus')
        self.assertLess(body.index('performHomeLayoutMutation(animated:'),body.index('withTransaction(rowTransaction)'))
        self.assertLess(body.index('withTransaction(rowTransaction)'),body.index('glassDashboardState.content = content'))
        self.assertLess(body.index('glassDashboardState.content = content'),body.index('invalidateIntrinsicContentSize()'))
        self.assertIn('rowTransaction.disablesAnimations = !animateRows',body)
        self.assertIn('self.homeDashboardCanAnimateContent',body)
    def test_readiness_does_not_trigger_material_resize_animation(self):
        body=G.split('func layoutDiffers(from other: Content)',1)[1].split('\n        }',1)[0]
        for field in ('statusLines','needsCertificate','browserCopyAddress','browserCopyAddressLabel','browserAddressCopied','showsAirPlayPicker'):
            self.assertIn(field+' != other.'+field,body)
        self.assertNotIn('airPlayPickerReady',body)
    def test_mode_label_updates_in_coordinated_transaction(self):
        body=method(C,'refreshDerPlayPanel').split('if glassDashboardState.mode != modeTitle',1)[1]
        self.assertLess(body.index('performHomeLayoutMutation'),body.index('glassDashboardState.mode = modeTitle'))
        self.assertIn('withTransaction(transaction)',body)
        self.assertIn('transaction.disablesAnimations',body)
    def test_material_does_not_have_second_implicit_animation(self):
        body=G.split('@MainActor struct DerPlayGlassDashboard: View',1)[1].split('private final class DerPlayCircularPlaybackButton',1)[0]
        self.assertNotIn('.animation(',body)
        self.assertIn('.frame(width: state.layoutWidth, alignment: .topLeading)',body)
        self.assertIn('glassEffect(.regular',body)
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)
