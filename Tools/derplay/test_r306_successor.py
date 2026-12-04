"""R306 source lifecycle checks, not UIKit runtime acceptance."""
from current_source_integrity import ROOT, verify_bytes
import json, unittest
from test_glass_ui import method

class R306Tests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_system_exit_reuses_cleanup_without_second_dismiss(self):
        source=(ROOT/'App/ReceiverViewController.swift').read_text()
        show=method(source,'showFullscreen')
        historical = verify_bytes(ROOT, 'App/ReceiverViewController.swift', source.encode()).decode()
        self.assertIn('options.interactiveDismissShouldBegin = { _ in false }',method(historical,'showFullscreen'))
        self.assertIn('self.dismissNativeFullscreen(animated: true, systemInitiated: true)',show)
        dismiss=method(source,'dismissNativeFullscreen')
        branch=dismiss.split('if systemInitiated {',1)[1].split('} else if alreadyDetached {',1)[0]
        self.assertNotIn('controller.dismiss(',branch)
        shared=dismiss.split('controller.systemDismissalDidSettle =',1)[1].split('if systemInitiated {',1)[0]
        for token in ('self.fullscreenExitRotationID == exitID','self.fullscreenController === controller','self.cancelNativeFullscreenDismissal','finishDismissal(self, controller)'):
            self.assertIn(token,shared)
        self.assertLess(dismiss.index('controller.systemDismissalDidSettle ='),dismiss.index('if systemInitiated {'))
        self.assertLess(dismiss.index('videoSurface.releaseAllTouches()'),dismiss.index('if systemInitiated {'))
        native=source.split('private final class NativeVideoFullscreenController:',1)[1]
        self.assertIn('isModalInPresentation = true',native)
        begin=method(native,'viewWillDisappear')
        self.assertIn('guard isBeingDismissed',begin)
        self.assertIn('coordinator.viewController(forKey: .from) === self',begin)
        self.assertIn('systemDismissalWillBegin?(coordinator)',begin)
        for name,value in [('viewDidDisappear','false'),('viewDidAppear','true')]:
            body=method(native,name)
            self.assertLess(body.index('systemDismissalDidSettle = nil'),body.index('callback?('+value+')'))
        self.assertIn('self.presentingViewController == nil',method(native,'viewDidDisappear'))
        self.assertIn('controller.systemDismissalDidSettle = nil',method(source,'cancelNativeFullscreenDismissal'))
        self.assertIn('controller.systemDismissalWillBegin = nil',dismiss)
