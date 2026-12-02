"""R242 source integration guards and portable Swift history policy smoke, not UIKit execution."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
import candidate_lock
guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER, method

class R242Tests(unittest.TestCase):
    def test_saved_ratio_scope_and_live_report_priority(self):
        body = method(CONTROLLER, 'browserHistoricalRatio')
        for token in ('outputMode == .browser', 'videoOutputSwitch.isOn', 'followsCarScreen', 'modeControl.selectedSegmentIndex == 1', 'CarScreenStore.preferred()', 'BrowserInitialGeometry.savedRatio'):
            self.assertIn(token, body)
        plan = method(CONTROLLER, 'planDisplay')
        self.assertLess(plan.index('requestedRatio = (screen.width, screen.height)'), plan.index('let ratio = browserHistoricalRatio()'))
        self.assertIn('else if screen == nil, let ratio = browserHistoricalRatio()', plan)
        self.assertIn('config.browserAutoAdaptBeforeCarPlay = false', method(CONTROLLER, 'configureDisplay'))
        self.assertNotIn('CarScreenStore.preferred()', method(CONTROLLER, 'toggleReceiver'))

    def test_live_renderer_position_is_captured_before_reparent(self):
        show = method(CONTROLLER, 'showFullscreen')
        entry = method(CONTROLLER, 'coordinateNativeZoomEntry')
        # R295: UIKit computes Zoom geometry from the persistent source view.
        # These checks protect source identity and handoff timing, not frames.
        self.assertIn('videoSurface.superview === inlineVideoContainer', show)
        self.assertIn('controller.preferredTransition = .zoom(options: options)', show)
        self.assertIn('return self.inlineVideoContainer', show)
        self.assertIn('controller.entryWillAppear =', show)
        self.assertNotIn('container.addSubview(videoSurface)', show)
        self.assertNotIn('NSLayoutConstraint.deactivate(inlineVideoConstraints)', show)
        self.assertLess(show.index('controller.preferredTransition = .zoom'), show.index('present(controller, animated: true)'))
        self.assertLess(entry.index('coordinator.animate(alongsideTransition:'), entry.index('self.installFullscreenSurface(in: controller.view)'))
        self.assertIn('self.fullscreenController === controller', entry)
        for body in (show, entry):
            for forbidden in ('snapshotView(', 'UIGraphicsImageRenderer(', 'displayedPixelBuffer(', 'H264Surface('):
                self.assertNotIn(forbidden, body)
        install = method(CONTROLLER, 'installFullscreenSurface')
        for token in ('videoSurface.leadingAnchor.constraint', 'videoSurface.trailingAnchor.constraint', 'videoSurface.topAnchor.constraint', 'videoSurface.bottomAnchor.constraint', 'NSLayoutConstraint.activate(fullscreenSurfaceConstraints)'):
            self.assertIn(token, install)

    def test_native_rotation_and_portrait_return_use_live_layout(self):
        from r299_method_migration import check_rotation, check_return
        check_rotation(self, CONTROLLER, method)
        check_return(self, CONTROLLER, method)

    def test_controls_hidden_and_touches_disabled_until_completion(self):
        show = method(CONTROLLER, 'showFullscreen')
        self.assertLess(show.index('hidePreviewFullscreenButton()'), show.index('controller.entryWillAppear ='))
        self.assertLess(show.index('videoSurface.isUserInteractionEnabled = false'), show.index('controller.entryWillAppear ='))
        self.assertIn('self.coordinateNativeZoomEntry(coordinator, controller: controller, id: entryID)', show)
        self.assertIn('videoSurface.isUserInteractionEnabled = false', show)
        from r299_method_migration import check_oem_exit
        check_oem_exit(self, CONTROLLER, method)
        self.assertNotIn('fullscreenExitButton', CONTROLLER)
        self.assertNotIn('addFullscreenExitButton', CONTROLLER)
        # R293: presentation completion and modal dismissal replace the old in-view animator.
        self.assertLess(show.index('self.fullscreenEntryID == entryID'), show.index('self.fullscreenEntryID = nil'))
        completion = show[show.index('present(controller, animated: true)'):]
        self.assertLess(completion.index('self.fullscreenEntryID = nil'), completion.index('self.refreshFullscreenInteraction()'))
        interaction = method(CONTROLLER, 'refreshFullscreenInteraction')
        for token in ('running && displayedVideo', 'fullscreenEntryID == nil', 'fullscreenExitRotationID == nil', '!controller.geometryTransitioning', '!fullscreenStopPending', 'controller.viewIfLoaded?.window != nil', 'videoSurface.superview === fullscreenContainer', 'videoSurface.isUserInteractionEnabled = enabled'):
            self.assertIn(token, interaction)
        user = method(CONTROLLER, 'exitFullscreenAnimated')
        self.assertIn('dismissNativeFullscreen(animated: true)', user)
        dismiss = method(CONTROLLER, 'dismissNativeFullscreen')
        for token in ('videoSurface.releaseAllTouches()', 'videoSurface.isUserInteractionEnabled = false'):
            self.assertLess(dismiss.index(token), dismiss.index('controller.dismiss(animated:'))
        self.assertLess(dismiss.index('self.view.layoutIfNeeded()'), dismiss.index('self.fullscreenExitRotationID = nil'))
        self.assertLess(dismiss.index('self.fullscreenExitRotationID = nil'), dismiss.index('self.refreshInlineInteraction()'))
        cancel = method(CONTROLLER, 'cancelNativeFullscreenDismissal')
        self.assertLess(cancel.index('controller.view.layoutIfNeeded()'), cancel.index('fullscreenExitRotationID = nil'))
        self.assertLess(cancel.index('fullscreenExitRotationID = nil'), cancel.index('refreshFullscreenInteraction()'))

    def test_stop_cancels_entry_exit_and_cleans_constraints(self):
        from r299_method_migration import check_cleanup, check_cancel
        check_cleanup(self, CONTROLLER, method)
        check_cancel(self, CONTROLLER, method)
        self.assertIn('fullscreenEntryID == nil, fullscreenExitRotationID == nil', method(CONTROLLER, 'captureLocalDisplayEvidence'))

    def test_lock_parent_and_scope(self):
        parent = guard.ROOT / 'DerPlay/R241-candidate-lock.json'
        old = json.loads(parent.read_text())
        current = json.loads((guard.ROOT / 'DerPlay/R242-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(parent.read_bytes()), current['immediate_parent_lock_sha256'])
        self.assertEqual(old['historical_lock_sha256'], current['historical_lock_sha256'])
        self.assertEqual({n for n in old['files'] if old['files'][n] != current['files'][n]}, {'App/ReceiverViewController.swift'})
        self.assertEqual({n for n in old['methods'] if old['methods'][n] != current['methods'][n]}, {'configureDisplay', 'planDisplay', 'showFullscreen', 'hideFullscreen'})
        for n in guard.METHODS:
            guard.check_method(self, n, CONTROLLER, method)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_portable_history_smoke(self):
        section = CONTROLLER.split('enum BrowserInitialGeometry {', 1)[1].split('// R241: platform-independent', 1)[0]
        with tempfile.TemporaryDirectory(prefix='derplay-r242-') as tmp:
            tmp = Path(tmp)
            pure = tmp / 'BrowserInitialGeometry.swift'
            pure.write_text('import Foundation\nenum BrowserInitialGeometry {' + section)
            binary = tmp / 'history-smoke'
            sources = ['Sources/TDSCarKitCore/Localization.swift', 'App/CarScreenStore.swift', 'DerPlay/Extensions/DisplayGeometry.swift', 'Tools/derplay/BrowserInitialGeometrySmoke.swift']
            subprocess.run(['swiftc', '-swift-version', '5', str(pure), *[str(guard.ROOT / n) for n in sources], '-o', str(binary)], check=True)
            result = subprocess.run([str(binary)], check=True, capture_output=True, text=True)
            self.assertIn('17/17 PASS', result.stdout)
            print(result.stdout.strip())
