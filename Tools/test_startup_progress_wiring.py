#!/usr/bin/env python3
"""Verify actual startup progress callback chain; Core tests exercise its decision table."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def text(name):return (root/name).read_text()
probe=text('App/Protocols/CarPlay/Connection/SameDeviceProbe.swift'); host=text('App/DerPlay/UI/ReceiverViewController.swift'); receiver=text('App/Protocols/CarPlay/Receiver/NativeReceiver.swift'); adapter=text('App/Protocols/CarPlay/Session/CarPlayControlSession.swift'); media=text('App/Protocols/CarPlay/Media/CarPlayMediaSession.swift')
for token in ('startupProgress.deadlineFailure(', 'startupProgress.note(next,', 'startupProgress.markVerified()', 'startupProgress.markVideo()', 'startupProgress.reset()'):
    assert token in probe,token
assert 'private var controlVerified = false' not in probe and 'private var receivedVideo = false' not in probe
assert 'receiver.onStartupMilestone = { [weak self] in self?.sameDevice.noteStartupMilestone($0) }' in host
assert 'if #unavailable(iOS 17.0) { config.tracksLocalOpeningPicture = true }' in host
assert 'configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture' in text('App/DerPlay/Adapters/ReceiverAppHost.swift')
assert 'self.reportStartupMilestone(.controlTCP)' in receiver and 'state.onStartupMilestone?(milestone)' in receiver
assert 'self.sessionManager.isControlReceiving(ticket, connection: connection, session: state)' in receiver
assert 'state.media === media else { return }' in receiver
assert 'onStartupMilestone?(.record)' in adapter and 'tracksOpeningPicture: tracksOpeningPicture' in adapter
assert 'guard self.media != nil else' in adapter
assert 'onStartupMilestone?(.screenSetup)' in media and media.count('onStartupMilestone?(.videoTCP)')==2
assert 'self.tracksOpeningPicture = verifiedStreams != nil || tracksOpeningPicture' in media
assert 'self.videoPackets == 0 || (self.tracksOpeningPicture && self.screen?.hasOpeningPicture == false)' in media
assert 'import DerPlayCore' not in media and 'import DerPlayCore' not in adapter
print('PASS: actual host/RTSP/media SDK milestone wiring, Core startup state and original first-picture recovery; Apple sockets and actual video pending')

# A local source may have delivered video while the phone preview is suspended.
first_video = host.split("receiver.onProjectionVideoReady =", 1)[1].split("receiver.onListening =", 1)[0]
startup_watch = host.split("private func watchStartupAddress(", 1)[1].split("private func checkAccessoryRecovery(", 1)[0]
probe_finished = host.split("sameDevice.onFinished =", 1)[1].split("wifiPathMonitor.pathUpdateHandler =", 1)[0]
assert "self.sameDevice.didReceiveVideo()" in first_video
assert "self.networkStartupTask?.cancel()" in first_video
assert "!self.sourceVideoReadyForAutomation" in startup_watch
assert probe_finished.index("if self.sourceVideoReadyForAutomation") < probe_finished.index('self.stop(reason: "accessory-startup-failure")')
assert "displayedVideo" not in probe_finished

# A transient listener or media event may request a keyframe but never
# replaces a running accessory or projection. Only the startup branch may start it.
listener = host.split("receiver.onListening = { [weak self] port in", 1)[1].split("prepareExternalOutput", 1)[0]
recovery = host.split("private func checkAccessoryRecovery(", 1)[1].split("private func stop(reason:", 1)[0]
receiver_check = receiver.split("func checkVideoAfterInterruption(", 1)[1].split("func requestKeyFrame(", 1)[0]
legacy_video = media.split("private func setupLegacyScreen(", 1)[1].split("private func acceptVideo(", 1)[0]
assert listener.index("self.activeAccessoryConfiguration = live") < listener.index("self.checkAccessoryRecovery(")
assert "receiver.onSourceVideoClosed =" in host
assert "self.onVideoSourceState?(sourceID, false)" in legacy_video
assert "verifiedControlSessionID == sessionID" in receiver
assert "picture >= started" in receiver_check and "self.runtime.isCurrent(run)" in receiver_check
assert "requestKeyFrameOnQueue" in receiver_check
assert "sameDevice.start(" not in recovery and "stop(" not in recovery
assert "onStalled" not in receiver_check and "stop(" not in receiver_check
assert 'stop(reason: "playback-toggle")' in host and 'CarPlay 全局停止：reason=' in host
print("PASS: source-driven interruption diagnostics and stop attribution without replacing an established projection")

# One limited UIKit task per observed system call. End it when the call ends,
# on expiry, and on explicit projection teardown; an expiry must not rearm it.
continuity = host.split("private func updateCallContinuity()", 1)[1].split("private func scheduleBackgroundContinuationRetry", 1)[0]
expiry = continuity.split("beginBackgroundTask(withName:", 1)[1].split("log(callBackgroundTask", 1)[0]
restart = host.split("private func restartCarPlay(", 1)[1].split("private static let carButtonIcon", 1)[0]
audio = text("App/BackgroundKeepAlive.swift")
assert "systemCalls.calls.contains { !$0.hasEnded }" in host
assert "systemCalls.setDelegate(self, queue: .main)" in host
assert "guard running, sourceVideoReadyForAutomation else" in continuity
assert continuity.index("requestedCallBackgroundTask = true") < continuity.index("beginBackgroundTask(withName:")
assert "self.endCallBackgroundTask()" in expiry and "requestedCallBackgroundTask = false" not in expiry
assert "UIApplication.shared.endBackgroundTask(task)" in continuity
assert "self.callTransitionEndsAt == deadline" in continuity
assert "cancelCallBackgroundTask()" in host.split("private func stop(reason:", 1)[1].split("private func clearStartupHint", 1)[0]
assert restart.index("guard !isCallTransitionProtected") < restart.index('stop(reason: "automatic-restart"')
assert "keepAlive" not in continuity
assert "guard isRunning, player?.isPlaying != true, recoveryTicket == nil" in audio
assert 'defaults.object(forKey: "pictureInPictureEnabled") as? Bool' in host
assert 'defaults.object(forKey: "pictureInPictureTiming") as? Int' in host
assert 'legacyPiPTiming.map { $0 > 0 } ?? true' in host
assert 'UserDefaults.standard.set(pictureInPictureSwitch.isOn, forKey: "pictureInPictureEnabled")' in host
assert "pictureInPicture.setAutomatic(running && displayedVideo && pictureInPictureSwitch.isOn" in host
assert "keepAliveSwitch" not in host and 'forKey: "backgroundKeepAlive"' not in host
assert 'if !keepAlive.isRunning, keepAlive.start()' in host
assert 'if running { keepAlive.start() }' in host
assert 'CWL("后台与画中画")' not in host
general_rows = host.split("let guideRows: [SettingsRow] = [", 1)[1].split("// R518 checked list", 1)[0]
assert all(label not in general_rows for label in ("关注作者", "请我喝杯咖啡", "反馈与建议", "电池与 BMS", "诊断与实验"))
# Build024 UI-only change: use the native switch after PiP; move battery fields into connection settings.
assert general_rows.index('CWL("使用说明")') < general_rows.index('CWL("画中画")')
assert 'CWL("深色模式")' not in general_rows and 'CWL("启动按钮玻璃")' not in general_rows
assert "SettingsSection(generalRows)" in general_rows
assert general_rows.index('CWL("主题")') < general_rows.index('CWL("画中画")') < general_rows.index('] + projectionActivitySettingsRow()') < general_rows.index('CWL("MFi 证书管理")') < general_rows.index('CWL("关于")')
assert 'CWL("车机自动启动（实验）")' not in general_rows
activity = host.split("private func projectionActivitySettingsRow()", 1)[1].split("private func projectionActivityBatterySections()", 1)[0]
assert '#available(iOS 16.2, *)' in activity and 'return []' in activity
assert '.control(CWL("灵动岛与实时活动")' in activity and '.page(' not in activity
assert 'savedSwitch(projectionActivityEnabledKey, defaultValue: projectionActivityDefaultEnabled)' in activity
assert 'refreshProjectionActivity(force: true)' in activity and 'endProjectionActivity(clearPhase: false)' in activity
assert 'private let projectionActivityDefaultEnabled = true' in host
battery = host.split("private func projectionActivityBatterySections()", 1)[1].split("private func handlebarPreference(", 1)[0]
assert '#available(iOS 16.2, *)' in battery and 'return []' in battery
assert 'savedSwitch(projectionBatteryOutputKey, defaultValue: projectsBatteryToActivity)' in battery
assert 'projectionBatteryFields.map' in battery and 'savedSwitch("projectionActivityBMS." + field.rawValue)' in battery
assert 'SettingsSection(CWL("BMS 显示内容")' in battery and '.control(CWL("在实时活动显示 BMS")' in battery
root_settings = host.split("fileprivate func rootSettingsPage(", 1)[1].split("// R518 checked list", 1)[0]
assert root_settings.index('if connectionOnly {') < root_settings.index('batterySettingsRow()') < root_settings.index('return sections') < root_settings.index('let generalRows: [SettingsRow]')
assert 'projectionActivityBatterySections()' not in general_rows and 'projectionActivitySettingsPage' not in host
assert 'liveActivityRows' not in host and 'liveActivityRows' not in text('App/ANTBMSController.swift')
saved_switch = host.split('private func savedSwitch(', 1)[1].split('private func projectionActivitySettingsRow()', 1)[0]
assert 'let control = UISwitch()' in saved_switch and 'UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue' in saved_switch
assert 'UserDefaults.standard.set(control.isOn, forKey: key)' in saved_switch
connection_rows = host.split("fileprivate func headUnitPage()", 1)[1].split("private func reloadVehiclePresets()", 1)[0]
assert "if localOnly || outputMode.isDedicatedBMSMode" in root_settings
assert "SettingsSection([batterySettingsRow()])" in root_settings
assert "sections.append(contentsOf: projectionActivityBatterySections())" not in root_settings
assert 'self.page(CWL("BMS 显示内容"))' in host
assert "extraDisplayRow" in text("App/ANTBMSController.swift")
assert "batterySettingsRow()" not in connection_rows
assert "if supportsInstrumentAutoStart {\n                sections.append(instrumentAutoStartSection(control: connectionAutoStartSwitch))" in connection_rows
instrument = host.split("private func instrumentAutoStartSection(control: UISwitch)", 1)[1].split("private func aboutDeviceSection()", 1)[0]
assert 'CWL("车机自动启动（实验）")' in instrument and 'CWL("检测到车机后自动启动")' in instrument
assert 'for control in [instrumentAutoStartSwitch, connectionAutoStartSwitch]' in host
assert 'control.addTarget(self, action: #selector(instrumentAutoStartChanged(_:)), for: .valueChanged)' in host
vehicle_rows = root_settings.split("let pictureRows = pictureSections.flatMap", 1)[1].split("var upstreamNetwork", 1)[0]
assert vehicle_rows.index('CWL("车辆设置")') < vehicle_rows.index('CWL("车辆按键")')
coordinator = text("App/DerPlay/Coordinators/DerPlaySettingsCoordinator.swift")
connection_additions = coordinator.split("static func append(", 1)[1].split("static func region(", 1)[0]
assert "static func connection(" not in coordinator
assert all(label not in connection_additions for label in ("CarPlay 外观", "驾驶位", "车把按键"))
assert 'CWL("显示车辆按钮")' not in host and "carButtonSwitch" not in host
assert "config.oemIconPNG = customVehicleIcon ?? mask ?? defaultVehicleIcon()" in host
assert "config.oemIconPrerendered = customVehicleIcon != nil || mask == nil" in host
assert "config.dockPosition = DerPlayDockPosition.saved(output: outputMode.rawValue)" in host
assert "config.rightHandDrive =" not in host and '"rightHandDrive"' not in host
assert "receiver.setNightMode(" not in host and '"carPlayAppearance"' not in host
assert '.page(CWL("声音")' not in vehicle_rows and "soundPage" not in host
assert "diagnosticsPage" not in host
assert 'self.carPlayAudioChannelSwitch()' in host
assert 'config.browserAudio = outputMode == .browser' in host
assert "keepAlive.isPlaying || pictureInPicture.canKeepSessionInBackground" in host
assert "profile.isAutomotiveEasyConn, self.lastProjectionPictureAt != nil" in receiver
print("PASS: system-call continuity, independent silent playback, explicit stop and the DerPlay PiP switch")
