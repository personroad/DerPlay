"""R240 source-level integration guards. UIKit/CarPlay device behavior is not executed here."""
import json
import unittest
from test_glass_ui import CONTROLLER, method
import candidate_lock
guard = candidate_lock.for_revision('R253')

class BrowserAdaptationTests(unittest.TestCase):
    def test_initial_session_does_not_wait_for_any_browser(self):
        cfg=method(CONTROLLER,'configureDisplay')
        self.assertIn('config.browserAutoAdaptBeforeCarPlay = false',cfg)
        self.assertIn('let plan = planDisplay(for: screen)',cfg)
        self.assertIn('config.width = plan.width; config.height = plan.height',cfg)
        self.assertIn('reportedScreen = nil; primaryViewer = nil',method(CONTROLLER,'toggleReceiver'))
        plan=method(CONTROLLER,'planDisplay')
        self.assertIn('requestedRatio = (cap.width, cap.height)',plan)
        self.assertIn('requestedRatio = (screen.width, screen.height)',plan)
        native=(guard.ROOT/'App/NativeReceiver.swift').read_text()
        listener=(guard.ROOT/'App/VideoOutputServer.swift').read_text().split('func waitForBrowserListener',1)[1].split('func append(',1)[0]
        self.assertIn('else if configuration.browserAudio',native)
        self.assertIn('if !self.readyBrowserListeners.isEmpty',listener)
        self.assertNotIn('clients.',listener)
        self.assertNotIn('returningViewer',listener)

    def test_real_viewport_without_fullscreen_requirement(self):
        report=method(CONTROLLER,'browserReportedDisplay')
        self.assertIn('display.map(CarScreenStore.recordCurrent)',report)
        self.assertIn('primaryViewer = viewerID',report)
        self.assertIn('browserReportSeenForSession = display != nil && viewerID != nil',report)
        self.assertIn('scheduleScreenAdaptation()',report)
        plan=method(CONTROLLER,'planDisplay')
        self.assertIn('if followsCarScreen, let screen, outputMode != .carLife',plan)
        self.assertIn('requestedRatio = (screen.width, screen.height)',plan)
        self.assertIn('DisplayGeometry.fitPreservingRatio',plan)
        for name in ('browserReportedDisplay','scheduleScreenAdaptation','adaptToPrimaryScreen'):
            self.assertNotIn('fillsScreen',method(CONTROLLER,name))
            self.assertNotIn('.fullscreen',method(CONTROLLER,name))

    def test_fixed_ratio_local_only_and_carlife_are_not_rebuilt_for_browser_geometry(self):
        for name in ('scheduleScreenAdaptation','adaptToPrimaryScreen'):
            body=method(CONTROLLER,name)
            self.assertIn('guard videoOutputSwitch.isOn, followsCarScreen, displayedVideo,',body)
            self.assertIn('browserReportSeenForSession, primaryViewer != nil else { return }',body)
        self.assertIn('outputMode != .carLife',method(CONTROLLER,'scheduleScreenAdaptation'))
        self.assertIn('if outputMode == .carLife { return }',method(CONTROLLER,'adaptToPrimaryScreen'))

    def test_first_frame_and_fresh_report_both_required(self):
        video=CONTROLLER.split('receiver.onVideo =',1)[1].split('antBMS.onLog',1)[0]
        self.assertLess(video.index('self.displayedVideo = true'),video.index('self.scheduleScreenAdaptation()'))
        start=method(CONTROLLER,'toggleReceiver')
        self.assertLess(start.index('browserReportSeenForSession = false'),start.index('configureDisplay(&config)',start.index('browserReportSeenForSession = false')))
        self.assertIn('browserReportSeenForSession = false',method(CONTROLLER,'stop'))
        self.assertIn('browserReportSeenForSession, primaryViewer != nil',method(CONTROLLER,'adaptToPrimaryScreen'))
        self.assertIn('self.reportedScreen = keepScreen; self.primaryViewer = keepViewer',method(CONTROLLER,'restartCarPlay'))

    def test_debounce_invalidates_old_session_callbacks(self):
        schedule=method(CONTROLLER,'scheduleScreenAdaptation')
        self.assertLess(schedule.index('cancelScreenAdaptation()'),schedule.index('screenAdaptationID = ticket'))
        self.assertIn('self.screenAdaptationID == ticket',schedule)
        self.assertIn('self.localStartupID == session',schedule)
        self.assertLess(schedule.index('self.screenAdaptationID = nil'),schedule.index('self.adaptToPrimaryScreen()'))
        self.assertIn('.now() + 1.5',schedule)
        cancel=method(CONTROLLER,'cancelScreenAdaptation')
        self.assertLess(cancel.index('screenAdaptationID = nil'),cancel.index('screenAdaptation?.cancel()'))
        for name in ('stop','pauseForegroundMaintenance'):
            self.assertIn('cancelScreenAdaptation()',method(CONTROLLER,name))

    def test_unsupported_or_near_identical_raster_preserves_running_session(self):
        adapt=method(CONTROLLER,'adaptToPrimaryScreen')
        self.assertIn('let wanted = planDisplay(for: screen)',adapt)
        self.assertIn('abs(a - b) * 25 <= max(a, b)',adapt)
        self.assertLess(adapt.index('guard !wanted.ratioUnsupported'),adapt.index('restartCarPlay('))
        self.assertLess(adapt.index('guard !changes.isEmpty'),adapt.index('restartCarPlay('))
        self.assertIn('pendingAutomaticRestart == nil',adapt)
        self.assertIn('UIApplication.shared.applicationState == .active',adapt)
        self.assertIn('modeControl.selectedSegmentIndex == 1',adapt)

    def test_stop_during_restart_is_cancel_not_start(self):
        start=method(CONTROLLER,'toggleReceiver')
        branch=start.split('if pendingAutomaticRestart != nil {',1)[1].split('}',1)[0]
        self.assertIn('cancelAutomaticRestart()',branch)
        self.assertIn('return',branch)
        cancel=method(CONTROLLER,'cancelAutomaticRestart')
        self.assertIn('pendingAutomaticRestart = nil',cancel)
        self.assertIn('setEditing(true)',cancel)
        restart=method(CONTROLLER,'restartCarPlay')
        self.assertIn('self.pendingAutomaticRestart == ticket',restart)
        self.assertLess(restart.index('self.pendingAutomaticRestart == ticket'),restart.index('self.toggleReceiver()'))
        self.assertLess(restart.index('self.cancelAutomaticRestart()'),restart.index('self.toggleReceiver()'))
        self.assertIn('self.localCarPlayAddress == restartAddress',restart)
        self.assertIn('self.currentPreferenceScope == scope',restart)

    def test_pending_restart_is_visible_and_editing_locked(self):
        panel=method(CONTROLLER,'refreshDerPlayPanel')
        self.assertIn('let active = running || waitingForNetwork || carLifeNegotiationTimeout != nil || pendingAutomaticRestart != nil',panel)
        self.assertIn('connectionControlLayer?.active = active',panel)
        self.assertIn('正在按新的画面设置重启 CarPlay',panel)
        restart=method(CONTROLLER,'restartCarPlay')
        self.assertLess(restart.index('pendingAutomaticRestart = ticket'),restart.index('setEditing(false)'))
        self.assertIn('connectionSettingsEditable: Bool { !running && !waitingForNetwork && pendingAutomaticRestart == nil }',CONTROLLER)
        self.assertIn('self.pendingAutomaticRestart == nil',method(CONTROLLER,'interconnectRows'))

    def test_initial_and_confirmed_raster_label(self):
        label=method(CONTROLLER,'actualOutputResolutionLabel')
        self.assertIn('(!running || liveDisplay == nil)',label)
        self.assertIn('let actual = running ? (liveDisplay ?? plan) : plan',label)
        self.assertIn('actual.width',label)
        self.assertIn('actual.height',label)

    def test_lock_scope_and_history(self):
        p=guard.ROOT/'DerPlay/R239-candidate-lock.json'
        previous=json.loads(p.read_text())
        current=json.loads((guard.ROOT/'DerPlay/R240-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),current['immediate_parent_lock_sha256'])
        self.assertEqual(current['previous_lock_sha256'],current['immediate_parent_lock_sha256'])
        self.assertEqual(previous['historical_lock_sha256'],current['historical_lock_sha256'])
        self.assertEqual(previous['additional_geometry_files'],current['additional_geometry_files'])
        changed={n for n in previous['files'] if previous['files'][n]!=current['files'][n]}
        self.assertEqual(changed,{'App/ReceiverViewController.swift'})
        n=next(iter(changed))
        self.assertEqual(previous['files'][n]['candidate_sha256'],current['files'][n]['r239_sha256'])
        changed_methods={n for n in previous['methods'] if previous['methods'][n]!=current['methods'][n]}
        self.assertEqual(changed_methods,{'toggleReceiver','configureDisplay','stop'})
        self.assertEqual(set(current['methods'])-set(previous['methods']),{'restartCarPlay'})
        for n in changed_methods:
            self.assertEqual(previous['methods'][n]['candidate_sha256'],current['methods'][n]['r239_sha256'])
        for n in changed_methods|{'restartCarPlay'}:
            guard.check_method(self,n,CONTROLLER,method)

if __name__=='__main__': unittest.main(verbosity=2)
