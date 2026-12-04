"""Source integration regression checks; UIKit runtime requires an Apple device."""
import unittest
from pathlib import Path
C=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
class PreviewStartupTests(unittest.TestCase):
    def test_first_frame_commits_anchor_then_card_then_input(self):
        body=C.split('if !self.displayedVideo {',1)[1].split('self.clearStartupHint()',1)[0]
        tokens=['self.displayedVideo = true','self.performHomeLayoutMutation(', 'self.refreshDerPlayPanel()', 'self.refreshDashboardStatus()', 'self.updateVideoAspect()', 'self.refreshInlineInteraction()', 'self.schedulePreviewGeometrySync()']
        positions=[body.index(t) for t in tokens]
        self.assertEqual(positions, sorted(positions))
        self.assertEqual(body.count('self.view.layoutIfNeeded()'),1)
        self.assertIn('if self.homeLayoutAnimator == nil { self.view.layoutIfNeeded() }',body)
        transaction=C.split('private func performHomeLayoutMutation(',1)[1].split('private func finishHomeLayoutForSystemTransition()',1)[0]
        commit=transaction.split('let applyLayout =',1)[1].split('if let animator =',1)[0]
        tokens=['mutation()', 'self.homeDashboardHost?.view.layoutIfNeeded()', 'self.view.layoutIfNeeded()', 'self.layoutPersistentVideoCard()', 'self.updateInlinePreviewShadow()']
        positions=[commit.index(t) for t in tokens]
        self.assertEqual(positions,sorted(positions))
        completion=transaction.split('animator.addCompletion',1)[1]
        self.assertLess(completion.index('self.layoutPersistentVideoCard()'), completion.index('self.refreshInlineInteraction()'))
    def test_anchor_observes_child_layout_and_coalesces(self):
        anchor=C.split('private final class PreviewGeometryAnchor:',1)[1].split('private final class PersistentVideoHost:',1)[0]
        for t in ('override func layoutSubviews()', 'lastFrame != frame || lastBounds != bounds','onGeometryChanged?()'):
            self.assertIn(t,anchor)
        self.assertIn('inlineVideoShadow.onGeometryChanged = { [weak self] in self?.schedulePreviewGeometrySync() }',C)
        body=C.split('private func schedulePreviewGeometrySync() {',1)[1].split('private func layoutPersistentVideoCard()',1)[0]
        for t in ('!previewGeometrySyncPending','previewGeometrySyncPending = true','DispatchQueue.main.async','self.previewGeometrySyncPending = false','self.running, self.displayedVideo','!self.rootFullscreenMounted','self.rootFullscreenMask == nil','self.rootCardAnimationID == nil','self.fullscreenContainer == nil','self.inlineGeometryTransitionID == nil','self.fullscreenEntryID == nil','self.fullscreenExitRotationID == nil','self.viewIfLoaded?.window != nil'):
            self.assertIn(t,body)
        self.assertLess(body.index('self.layoutPersistentVideoCard()'),body.index('self.refreshInlineInteraction()'))
if __name__=='__main__': unittest.main()
