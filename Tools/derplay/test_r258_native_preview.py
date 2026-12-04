"""R258 candidate: static integration guards, not UIKit runtime tests."""
import unittest, hashlib, json
from pathlib import Path
from test_glass_ui import CONTROLLER, method
ROOT=Path(__file__).resolve().parents[2]
class NativePreviewTests(unittest.TestCase):
    def test_preview_input_requires_visible_attached_nonempty_surface(self):
        gate=method(CONTROLLER, "refreshInlineInteraction")
        for token in ("!inlineVideoContainer.isHidden", "inlineVideoContainer.window != nil",
                      "videoSurface.bounds.width > 0", "videoSurface.bounds.height > 0"):
            self.assertIn(token, gate)

    def test_fullscreen_geometry_releases_touch_in_all_modes(self):
        body=method(CONTROLLER, "updateFullscreenSurfaceGeometry")
        self.assertIn("if changed { videoSurface.releaseAllTouches() }", body)
        self.assertLess(body.index("if changed { videoSurface.releaseAllTouches() }"),
                        body.index("constraint.constant = value"))
        self.assertNotIn("if livePaneActive && changed", body)

    def test_initial_preview_ratio_uses_stable_target_in_all_modes(self):
        start = CONTROLLER.index('private var displayAspectHeight: CGFloat')
        end = CONTROLLER.index('private func configureDisplay', start)
        body = CONTROLLER[start:end]
        self.assertIn('let target = stableHomePreviewDimensions()', body)
        self.assertNotIn('liveDisplay', body)
        self.assertNotIn('usesLocalPhoneGeometry', body)

    def test_preview_row_change_releases_only_inline_renderer_touches(self):
        body = method(CONTROLLER, 'updateVideoAspect')
        release = 'if self.videoSurface.superview === self.inlineVideoContainer { self.videoSurface.releaseAllTouches() }'
        self.assertIn(release, body)
        self.assertLess(body.index('guard changed else'), body.index(release))
        self.assertLess(body.index('let commit ='), body.index(release))
        self.assertLess(body.index(release), body.index('videoHeight.isActive = false'))
        self.assertIn('performHomeLayoutMutation(animated: animate, commit)', body)

    def test_offscreen_preview_picture_resize_does_not_cancel_fullscreen_touch(self):
        body = method(CONTROLLER, 'updateInlineSurfaceGeometry')
        release = 'if videoSurface.superview === inlineVideoContainer { videoSurface.releaseAllTouches() }'
        first = body[:body.index('// During native dismissal')]
        self.assertIn(release, first)
        self.assertLess(first.index(release), first.index('layoutPersistentVideoCard()'))
        self.assertEqual(first.count('videoSurface.releaseAllTouches()'), 1)
        remaining = body[body.index('// During native dismissal'):]
        self.assertLess(remaining.index('videoSurface.superview === inlineVideoContainer else { return }'),
                        remaining.index('videoSurface.releaseAllTouches()'))

    def test_inline_rotation_only_when_presentation_requires_it(self):
        body=method(CONTROLLER,'updateInlineSurfaceGeometry')
        self.assertIn('videoSurface.transform = .identity',body)
        self.assertIn('if presentation.rotated {',body)
        self.assertIn('CGAffineTransform(rotationAngle: .pi / 2)',body)
        self.assertIn('videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor',body)
        for edge in ('leading','trailing','top','bottom'):
            self.assertIn(f'videoSurface.{edge}Anchor.constraint(equalTo: inlineVideoContainer.{edge}Anchor)',body)
    def test_preview_card_fills_row_and_uses_presentation_ratio(self):
        layout = method(CONTROLLER,'layoutPersistentVideoCard')
        self.assertIn('inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)',layout)
        self.assertIn('target = inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)',layout)
        self.assertIn('let aspect = presentation.rowAspect',method(CONTROLLER,'updateVideoAspect'))
        self.assertIn('homePreviewPresentation(width: target.width, height: target.height)',method(CONTROLLER,'updateInlineSurfaceGeometry'))
    def test_placeholder_uses_same_picture_geometry(self):
        body=method(CONTROLLER,'configureDerPlayPreview')
        self.assertIn('derPlayPreviewPlaceholder.leadingAnchor.constraint(equalTo: inlineVideoShadow.leadingAnchor)',body)
        self.assertIn('derPlayPreviewPlaceholder.trailingAnchor.constraint(equalTo: inlineVideoShadow.trailingAnchor)',body)
        self.assertNotIn('placeholderPicture',body)
    def test_picture_ratio_wins_over_preferred_row_height(self):
        body=method(CONTROLLER,'updateInlineSurfaceGeometry')
        self.assertIn('target = inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)',method(CONTROLLER,'layoutPersistentVideoCard'))
        self.assertIn('videoSurface.transform = .identity',body)
        self.assertIn('videoHeight.priority = UILayoutPriority(999)',method(CONTROLLER,'updateVideoAspect'))
        self.assertNotIn('placeholderHeight',method(CONTROLLER,'updateVideoAspect'))
    def test_shadow_uses_stable_outer_picture_rect(self):
        self.assertIn('updateInlinePreviewShadow()',method(CONTROLLER,'viewDidLayoutSubviews'))
        body=method(CONTROLLER,'updateInlinePreviewShadow')
        self.assertIn('let rect = inlineVideoShadow.bounds',body)
        self.assertIn('inlineVideoShadow.layer.shadowPath',body)
    def test_home_layout_callback_is_preserved(self):
        body=method(CONTROLLER,'viewDidLayoutSubviews')
        self.assertIn('connectionControlLayer?.reconcileSettledLayout()',body)
        self.assertIn('captureLocalDisplayEvidence()',body)
    def test_native_modal_owns_orientation(self):
        self.assertIn('private final class NativeVideoFullscreenController: UIViewController',CONTROLLER)
        self.assertIn('modalPresentationStyle = .fullScreen',CONTROLLER)
        self.assertIn('guard let controller = fullscreenController, fullscreenExitRotationID == nil else { return .portrait }', CONTROLLER)
        self.assertIn('UIInterfaceOrientationMask.portrait.union(controller.orientationMask)', CONTROLLER)
        body=method(CONTROLLER,'showFullscreen')
        self.assertIn('present(controller, animated: true)',body)
        self.assertNotIn('view.addSubview(container)',body)
        self.assertNotIn('UIView.animate',body)
        self.assertNotIn('asyncAfter',body)
    def test_native_dismiss_restores_same_renderer(self):
        body=method(CONTROLLER,'dismissNativeFullscreen')
        self.assertIn('controller.dismiss(animated: animated)',body)
        self.assertIn('self.restoreInlineVideoSurface()',body)
        self.assertNotIn('rotationAngle',body)
        self.assertNotIn('UIView.animate',body)
        self.assertNotIn('asyncAfter',body)
        self.assertLess(body.index('controller.dismiss'),body.index('self.restoreInlineVideoSurface'))
    def test_stop_during_presentation_is_deferred(self):
        self.assertIn('fullscreenStopPending = true',method(CONTROLLER,'hideFullscreen'))
        self.assertIn('self.fullscreenStopPending || !self.displayedVideo',method(CONTROLLER,'showFullscreen'))
        self.assertIn('fullscreenExitRotationID == nil',method(CONTROLLER,'dismissNativeFullscreen'))
    def test_presentation_uses_native_preferred_orientation(self):
        self.assertIn('override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation', CONTROLLER)
        self.assertNotIn('requestGeometryUpdate', method(CONTROLLER, 'showFullscreen'))
        self.assertIn('scene.interfaceOrientation.isLandscape', method(CONTROLLER, 'dismissNativeFullscreen'))
    def test_rotation_locks_touch_and_oem_actions(self):
        body=method(CONTROLLER,'refreshFullscreenInteraction')
        self.assertIn('!controller.geometryTransitioning',body)
        self.assertIn('videoSurface.releaseAllTouches()',body)
        self.assertIn('videoSurface.isUserInteractionEnabled = enabled',body)
        self.assertIn('fullscreenController?.geometryTransitioning == true',method(CONTROLLER,'handleCarPlayVehicleButtonRequest'))
        self.assertIn('fullscreenController?.geometryTransitioning != true',method(CONTROLLER,'exitFullscreenAnimated'))
    def test_rotation_completion_is_generation_guarded(self):
        body=method(CONTROLLER,'finishGeometryTransition')
        self.assertIn('guard geometryTransitionID == id else { return }',body)
        self.assertIn('geometryTransitioning = false',body)
        self.assertIn('geometryTransitionChanged?()',body)
        self.assertIn('if !registered { finishGeometryTransition(id) }',CONTROLLER)
        self.assertIn('controller.geometryTransitionChanged = nil',method(CONTROLLER,'dismissNativeFullscreen'))
    def test_inline_return_waits_for_portrait_and_rotation_completion(self):
        body=method(CONTROLLER,'dismissNativeFullscreen')
        self.assertIn('self.inlinePortraitRecoveryPending = recoveryScene?.interfaceOrientation.isLandscape == true',body)
        self.assertNotIn('self.videoSurface.isUserInteractionEnabled = true',body)
        gate=method(CONTROLLER,'refreshInlineInteraction')
        self.assertIn('orientation == .portrait',gate)
        self.assertIn('inlineGeometryTransitionID == nil && !inlinePortraitRecoveryPending',gate)
        self.assertIn('videoSurface.releaseAllTouches()',gate)
    def test_inline_transition_completion_is_generation_guarded(self):
        body=method(CONTROLLER,'finishInlineGeometryTransition')
        self.assertIn('guard inlineGeometryTransitionID == id else { return }',body)
        self.assertIn('refreshInlineInteraction()',body)
        self.assertIn('inlineGeometryTransitionID != nil || inlinePortraitRecoveryPending',method(CONTROLLER,'handleCarPlayVehicleButtonRequest'))
    def test_restore_preserves_button_z_order_after_initial_setup(self):
        body=method(CONTROLLER,'restoreInlineVideoSurface')
        self.assertNotIn('fullscreenButton.superview === inlineVideoContainer',body)
        self.assertNotIn('insertSubview(videoSurface, belowSubview: fullscreenButton)',body)
        self.assertIn('inlineVideoContainer.addSubview(videoSurface)',body)
    def test_orientation_rejection_releases_only_current_recovery(self):
        body=method(CONTROLLER,'handleInlinePortraitRecoveryError')
        self.assertIn('guard inlinePortraitRecoveryID == id, fullscreenContainer == nil',body)
        self.assertIn('inlinePortraitRecoveryPending = false',body)
        self.assertIn('inlinePortraitRecoveryID = nil',body)
        self.assertIn('refreshInlineInteraction()',body)
        self.assertNotIn('videoSurface.isUserInteractionEnabled = true',body)
        dismiss=method(CONTROLLER,'dismissNativeFullscreen')
        self.assertIn('self.inlinePortraitRecoveryID = self.inlinePortraitRecoveryPending ? exitID : nil',dismiss)
        self.assertIn('handleInlinePortraitRecoveryError(exitID, error: error)',dismiss)
    def test_successful_portrait_recovery_invalidates_error_callback(self):
        body=method(CONTROLLER,'refreshInlineInteraction')
        self.assertIn('orientation == .portrait',body)
        self.assertIn('inlinePortraitRecoveryID = nil',body)
        self.assertIn('inlineGeometryTransitionID == nil && !inlinePortraitRecoveryPending',body)
    def test_no_scene_does_not_wait_for_unrequested_rotation(self):
        body=method(CONTROLLER,'dismissNativeFullscreen')
        self.assertIn('let recoveryScene = self.view.window?.windowScene',body)
        self.assertIn('self.inlinePortraitRecoveryPending = recoveryScene?.interfaceOrientation.isLandscape == true',body)
        self.assertIn('if let scene = recoveryScene, scene.interfaceOrientation.isLandscape',body)
        self.assertIn('self.inlinePortraitRecoveryID = self.inlinePortraitRecoveryPending ? exitID : nil',body)
    def test_inline_picture_and_row_use_stable_target_but_crop_uses_session_plan(self):
        expected = 'let plan = running ? (liveDisplay ?? planDisplay(for: targetScreen)) : planDisplay(for: targetScreen)'
        self.assertIn(expected, method(CONTROLLER, 'updateInlineSurfaceGeometry'))
        self.assertNotIn(expected, method(CONTROLLER, 'updateVideoAspect'))
        for name in ('updateVideoAspect','updateInlineSurfaceGeometry'):
            self.assertIn('stableHomePreviewDimensions()', method(CONTROLLER, name))
    def test_fullscreen_evidence_waits_for_active_controller_and_settled_geometry(self):
        capture = method(CONTROLLER, 'captureLocalDisplayEvidence')
        for token in ('let controller = fullscreenController', '!controller.geometryTransitioning',
                      'controller.viewIfLoaded === container', 'controller.transitionCoordinator == nil',
                      'fullscreenEntryID == nil', 'fullscreenExitRotationID == nil'):
            self.assertIn(token, capture)
        native = CONTROLLER.split('private final class NativeVideoFullscreenController:', 1)[1]
        self.assertIn('layoutChanged?()', method(native, 'viewDidAppear'))
    def test_disconnected_video_cannot_reenable_touch(self):
        for name in ('refreshFullscreenInteraction', 'refreshInlineInteraction'):
            self.assertIn('let enabled = running && displayedVideo &&', method(CONTROLLER, name))
        stop = method(CONTROLLER, 'stop')
        self.assertLess(stop.index('videoSurface.releaseAllTouches()'), stop.index('running = false'))
        self.assertLess(stop.index('videoSurface.isUserInteractionEnabled = false'), stop.index('videoSurface.reset()'))
        self.assertIn('fullscreenStopPending = true\n            refreshFullscreenInteraction()', method(CONTROLLER, 'hideFullscreen'))
        self.assertIn('self.displayedVideo = true; self.statusLabel.text', CONTROLLER)
        self.assertIn('self.refreshInlineInteraction()', CONTROLLER.split('self.displayedVideo = true;', 1)[1].split('self.startRuntimeNetworkRecoveryIfNeeded()', 1)[0])
    def test_entry_does_not_overlap_system_transition(self):
        body = method(CONTROLLER, 'showFullscreen')
        self.assertIn('guard running, displayedVideo', body)
        self.assertIn('!isBeingDismissed, transitionCoordinator == nil', body)
    def test_detached_scene_releases_pending_recovery_without_enabling_touch(self):
        body=method(CONTROLLER,'refreshInlineInteraction')
        self.assertIn('orientation == .portrait || orientation == nil',body)
        self.assertIn('inlinePortraitRecoveryID = nil',body)
        self.assertIn('&& view.window?.windowScene != nil',body)
        self.assertIn('inlineGeometryTransitionID == nil',body)
    def test_oem_protocol_and_policy_untouched(self):
        from candidate_lock import check_current_inventory
        check_current_inventory(self)
        for name in ('App/NativeReceiver.swift','App/CarPlayVehicleButtonPolicy.swift','Tools/derplay/CarPlayVehicleButtonSmoke.swift'):
            self.assertTrue((ROOT/name).is_file())
if __name__=='__main__': unittest.main(verbosity=2)
