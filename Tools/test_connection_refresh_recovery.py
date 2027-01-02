#!/usr/bin/env python3
"""Exercise the actual manual refresh coordinator with deterministic host effects.

The Foundation state/store and extracted production coordinator methods are compiled;
UIKit, actual Wi-Fi/CarPlay transport and destination rendering are not simulated as proof.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
vc = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
model = root/'App/DerPlay/Services/DerPlayConnectionProfiles.swift'
queue = root/'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift'

def section(start, end):
    return vc[vc.index(start):vc.index(end, vc.index(start))]

coordinator = section('    private func beginWholeConnectionRefresh(', '    private var fetchingNetwork')
coordinator = coordinator.replace('private func ', 'func ').replace('DispatchQueue.main.asyncAfter(deadline: .now() + ', 'Scheduler.shared.schedule(after: ')
apply = section('    private func restoreConnectionTarget(', '    private func withConnectionProfileRollback(').replace('private func ', 'func ').replace('UserDefaults.standard.bool(forKey: "experimentalInstrumentAutoStart")', 'defaults.bool(forKey: "experimentalInstrumentAutoStart")')
start = section('        guard pendingSettingsRefreshID == nil, !physicalSafeArea.isCalibrating,', '        // Remote iPad projection uses its existing separate client path.')
stop = section('        let refreshFailure = [', '        log("CarPlay 全局停止')
finish = section('        log(CWL("CarPlay 接收已停止"))', '    private func clearStartupHint()')
first = section('            receiver.onProjectionVideoReady =', '            receiver.onListening =')
assert first.index('self.localStartupID == startupID') < first.index('self.sourceVideoReadyForAutomation = true') < first.index('self.connectionRefreshSourceReady()')
assert 'self.connectionRefreshSourceReady()' not in section('            receiver.onListening =', '            prepareExternalOutput(configuration: config)')
assert 'if let target = wholeConnectionTarget { beginWholeConnectionRefresh(target); return }' in vc
assert 'connectionRefreshRecovery == nil' in section('    private func stageDetachedConnection(', '    private func detachedConnectionSections(')
assert 'refreshRecoveryRequiresManualStart' in section('    private func probeAutomotiveAutoStart()', '    @objc private func modeChanged()')
assert 'failedConnectionRefreshTarget' in section('    private func connectionProfilesPage()', '    private func validateConnectionProfileReferences(')
assert 'private func activateConnectionProfile(' not in vc and 'pendingSavedConnectionID' not in vc
assert '$0.profileID == id && $0.baseline.editorMatches(target.snapshot)' in vc

fixture = r'''
import Foundation
func CWL(_ text: String) -> String { text }
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
final class Scheduler {
    static let shared = Scheduler()
    var now = 0.0
    var jobs: [(Double, Int, () -> Void)] = []
    var serial = 0
    func schedule(after: Double, _ job: @escaping () -> Void) { serial += 1; jobs.append((now + after, serial, job)) }
    func advance(_ seconds: Double) {
        let end = now + seconds
        while let next = jobs.enumerated().min(by: { ($0.element.0, $0.element.1) < ($1.element.0, $1.element.1) }), next.element.0 <= end {
            let job = jobs.remove(at: next.offset); now = job.0; job.2()
        }
        now = end
    }
    func reset() { now = 0; jobs = []; serial = 0 }
}
final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
}
final class Button { var isEnabled = true }
final class Label { var text = "" }
final class PhysicalArea { var isCalibrating = false }
final class AutoStart {
    var instrumentResets = 0, automotiveResets = 0
    func invalidate() {}
    func suppressInstrument(_ key: String?) { instrumentResets += 1 }
    func clearAutomotiveSuppression() { automotiveResets += 1 }
}
final class Scanner { func stop() {} }
final class Host {
    let defaults: UserDefaults
    let connectionProfiles: DerPlayConnectionProfileStore
    var connectionRefreshRecovery: DerPlayConnectionRefreshRecovery?
    var failedConnectionRefreshTarget: DerPlayConnectionTarget?
    var connectionDraftCache = DerPlayConnectionDraftCache()
    var refreshRecoveryRequiresManualStart = false
    var pendingSettingsRefreshID: UUID?
    var localStartupID: UUID? = UUID()
    var pendingConnectionSettings = DerPlayPendingConnectionSettings()
    var wholeConnectionTarget: DerPlayConnectionTarget? { pendingConnectionSettings.value("wholeConnection", fallback: Optional<DerPlayConnectionTarget>.none) }
    var connectionRefreshCanCancel: Bool { connectionRefreshRecovery != nil && pendingSettingsRefreshID == nil && !running && !waitingForNetwork }
    var canStageWholeConnection: Bool { pendingSettingsRefreshID == nil && !waitingForNetwork && !physicalSafeArea.isCalibrating }
    var profileDeviceOperationsIdle = true
    var running = true, waitingForNetwork = false, isCallTransitionProtected = false
    var projectionAvailable = true, derPlayIdentityImporting = false, wifiAddSavePending = false, wifiJoinPending = false
    var derPlayIdentityPicker: Int? = nil, carLinkPairingAlert: Int? = nil
    var presentedViewController: Int? = nil, settingsNavigation: Host? = nil
    let startButton = Button(), modeControl = Button(), statusLabel = Label(), physicalSafeArea = PhysicalArea()
    let deviceAutoStart = AutoStart()
    var ninebotProbeCancellations = 0
    func cancelNinebotAutoStartProbe() { ninebotProbeCancellations += 1 } // socket lifecycle covered by independent loopback test
    var motorcycleScanGeneration = 0, motorcycleScanner: Scanner? = nil
    var invalidNames = Set<String>(), failApplyOnce = Set<String>()
    enum Start { case start, refuse, wait }
    var startPlan: [Start] = []
    var started: [String] = [], stops: [String] = [], alerts: [String] = [], applied: [String] = []
    var currentName: String { defaults.string(forKey: "receiverName") ?? "" }
    var automotiveAutoStartEnabled: Bool { defaults.bool(forKey: "derplay.automotiveEasyConn.autoStart") }
    init() {
        let suite = "DerPlay.Refresh.Test." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        connectionProfiles = .init(defaults: defaults)
        defaults.set("old", forKey: "receiverName")
        defaults.set(1, forKey: "connectionMode")
        defaults.set("SECRET-FIXTURE", forKey: "wifiPassword")
    }
    func captureConnectionProfile() throws -> DerPlayConnectionSnapshot { try .capture(defaults, network: nil, ninebotSelections: [:]) }
    func name(_ snapshot: DerPlayConnectionSnapshot) -> String { (try? snapshot.decodedValues()["receiverName"] as? String) ?? "" }
    func validateConnectionProfileReferences(_ snapshot: DerPlayConnectionSnapshot) throws {
        _ = try snapshot.decodedValues()
        if invalidNames.contains(name(snapshot)) { throw DerPlayProfileError.missing }
    }
    func applyConnectionProfile(_ snapshot: DerPlayConnectionSnapshot) throws {
        applied.append(name(snapshot))
        try snapshot.apply(to: defaults)
        if failApplyOnce.remove(name(snapshot)) != nil { throw DerPlayProfileError.unavailable }
    }
    func withConnectionProfileRollback(_ action: () throws -> Void) throws { try action() }
    func pendingSettingsError() -> String? {
        do { guard let target = wholeConnectionTarget else { return "missing target" }; try validateConnectionProfileReferences(target.snapshot); return nil }
        catch { return "invalid target" }
    }
    func pendingSettingsChanged() {}
    func refreshConnectionProfilePresentation() {}
    func refreshHomePlaybackMaterial() {}
    func setPlaybackActionTitle(_ title: String) {}
    func log(_ message: String) {}
    func alert(_ title: String, _ message: String) { alerts.append(message) }
    func profileMessage(_ error: Error) -> String { "invalid configuration" }
    func stage() throws -> (DerPlayConnectionTarget, UUID, UUID) {
        let old = try captureConnectionProfile()
        let oldID = try connectionProfiles.add(name: "Old", summary: "", snapshot: old)
        try connectionProfiles.applyTarget(.init(profileID: oldID, snapshot: old), validate: { _ in }, capture: { old }, apply: { _ in })
        var new = old; try new.setDraftPreference("receiverName", "new")
        let newID = try connectionProfiles.add(name: "New", summary: "", snapshot: new)
        let target = DerPlayConnectionTarget(profileID: newID, snapshot: new)
        pendingConnectionSettings.stage("wholeConnection", current: Optional<DerPlayConnectionTarget>.none, value: Optional(target)) { _ in }
        return (target, oldID, newID)
    }
    func stop(reason: String) {
''' + stop + r'''
        stops.append(reason); running = false; waitingForNetwork = false; localStartupID = nil
        physicalSafeArea.isCalibrating = false
''' + finish + r'''
    func toggleReceiver() {
''' + start + r'''
        started.append(currentName)
        let action = startPlan.isEmpty ? .start : startPlan.removeFirst()
        switch action {
        case .refuse: return
        case .wait: waitingForNetwork = true
        case .start: running = true; localStartupID = UUID()
        }
    }
''' + coordinator + apply + r'''
}
func fresh() throws -> (Host, DerPlayConnectionTarget, UUID, UUID) {
    Scheduler.shared.reset(); UIApplication.shared.applicationState = .active
    let h = Host(); let (target, a, b) = try h.stage(); return (h, target, a, b)
}
func assertRestored(_ h: Host, _ id: UUID) throws {
    check(h.currentName == "old", "original preferences restored")
    check(try! h.connectionProfiles.load().activeID == id, "original selected ID restored")
    check(h.defaults.string(forKey: "wifiPassword") == "SECRET-FIXTURE", "credential untouched")
    check(h.wholeConnectionTarget == nil, "failed target is not automatically pending")
    check(h.failedConnectionRefreshTarget != nil, "failed target retained for explicit editing")
}
// Preference-change suppression resets belong to a successful stopped transaction,
// not an attempted application that throws and rolls its settings back.
do {
    let (h,t,_,_) = try fresh(); h.running = false
    var changed=t.snapshot
    try changed.setDraftPreference("experimentalInstrumentAutoStart",true)
    let target=DerPlayConnectionTarget(profileID:nil,snapshot:changed)
    h.failApplyOnce=["new"]
    do { try h.restoreConnectionTarget(target); preconditionFailure("expected apply failure") } catch {}
    check(h.deviceAutoStart.instrumentResets == 0,"failure does not clear suppression")
    try h.restoreConnectionTarget(target)
    check(h.deviceAutoStart.instrumentResets == 1,"successful preference change clears suppression once")
}
// Invalid original means no stop, no apply and no startup.
do {
    let (h,t,_,_) = try fresh(); h.invalidNames = ["old"]
    h.beginWholeConnectionRefresh(t)
    check(h.stops.isEmpty && h.running && h.wholeConnectionTarget == t && h.alerts.count == 1, "preflight fails before stop")
}
// Successful target: no automatic rollback or delayed watchdog after source video.
do {
    let (h,t,_,b) = try fresh(); h.beginWholeConnectionRefresh(t)
    check(!h.running && h.currentName == "old", "old stopped before application")
    Scheduler.shared.advance(1.5)
    check(h.started == ["new"] && h.connectionRefreshRecovery?.phase == .targetStarting, "target start")
    check(h.ninebotProbeCancellations == 1, "manual refresh startup releases any Ninebot probe")
    check(try! h.connectionProfiles.load().activeID == b, "target selected")
    h.connectionRefreshSourceReady(); Scheduler.shared.advance(200)
    check(h.running && h.connectionRefreshRecovery == nil && h.failedConnectionRefreshTarget == nil && h.stops == ["settings-refresh"], "source success retires timers")
}
// Target apply partially writes then throws; store rolls back and original starts once.
do {
    let (h,t,a,_) = try fresh(); h.failApplyOnce = ["new"]
    h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(3)
    try assertRestored(h,a)
    check(h.started == ["old"] && h.applied == ["new","old","old"], "one original start after failed apply")
    h.connectionRefreshSourceReady(); Scheduler.shared.advance(200)
    check(h.running && h.connectionRefreshRecovery == nil && !h.refreshRecoveryRequiresManualStart, "original source confirmation")
}
// A target reference can disappear after preflight and after the old stop.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); h.invalidNames.insert("new")
    Scheduler.shared.advance(3); try assertRestored(h,a)
    check(h.started == ["old"] && h.applied == ["old"], "late target validation failure restores old")
}
// Target synchronous start refusal and actual receiver/network failure events.
for reason in ["refusal", "receiver-failure", "bluetooth-receiver-failure", "accessory-startup-failure", "network-startup-timeout", "instrument-recovery-expired"] {
    let (h,t,a,_) = try fresh()
    if reason == "refusal" { h.startPlan = [.refuse,.start] }
    if reason == "network-startup-timeout" { h.startPlan = [.wait,.start] }
    h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    if reason != "refusal" { h.stop(reason: reason) }
    // Duplicate terminal notification cannot start a second recovery.
    h.connectionRefreshStartupFailed(); Scheduler.shared.advance(1.5)
    try assertRestored(h,a)
    check(h.started == ["new","old"], "single fallback for \(reason)")
    h.connectionRefreshSourceReady(); Scheduler.shared.advance(200)
    check(h.running && h.started == ["new","old"], "no fallback loop")
}
// Actual automatic native restart remains part of the same target attempt.
do {
    let (h,t,_,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    h.stop(reason: "automatic-restart"); h.toggleReceiver()
    check(h.connectionRefreshRecovery?.phase == .targetStarting && h.started == ["new","new"], "native recovery preserved")
    h.connectionRefreshSourceReady(); Scheduler.shared.advance(200)
    check(h.failedConnectionRefreshTarget == nil && h.running, "native retry successful")
}
// Background/call: never initiate a recovery start until both safe.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    UIApplication.shared.applicationState = .background; h.stop(reason: "receiver-failure")
    Scheduler.shared.advance(20); check(h.started == ["new"], "no background start")
    UIApplication.shared.applicationState = .active; h.isCallTransitionProtected = true
    Scheduler.shared.advance(20); check(h.started == ["new"], "no call-protected start")
    h.isCallTransitionProtected = false; Scheduler.shared.advance(2)
    try assertRestored(h,a); check(h.started == ["new","old"], "foreground recovery resumes")
}
// A switch to background during the settling window restores old, not new.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); UIApplication.shared.applicationState = .background
    Scheduler.shared.advance(10); check(h.started.isEmpty && h.currentName == "old", "no target applied offscreen")
    UIApplication.shared.applicationState = .active; Scheduler.shared.advance(2)
    try assertRestored(h,a); check(h.started == ["old"], "old start after settling interrupted")
}
// Watchdog uses foreground safe startup ticks only; one target and one original attempt.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    UIApplication.shared.applicationState = .background; Scheduler.shared.advance(300)
    check(h.running && h.started == ["new"], "watchdog suspended in background")
    UIApplication.shared.applicationState = .active; h.isCallTransitionProtected = true; Scheduler.shared.advance(150)
    check(h.started == ["new"], "watchdog suspended during call")
    h.isCallTransitionProtected = false; Scheduler.shared.advance(119)
    check(h.started == ["new"], "no premature timeout")
    Scheduler.shared.advance(2.5); try assertRestored(h,a)
    check(h.started == ["new","old"], "bounded foreground fallback")
    Scheduler.shared.advance(120)
    check(!h.running && h.connectionRefreshRecovery == nil && h.refreshRecoveryRequiresManualStart, "original timeout requires manual start")
    Scheduler.shared.advance(200); check(h.started == ["new","old"], "no third attempt")
}
// Rollback validation fails: do not start an unknown/wrong configuration.
do {
    let (h,t,_,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    h.invalidNames.insert("old"); h.stop(reason: "receiver-failure"); Scheduler.shared.advance(1.5)
    check(!h.running && h.started == ["new"] && h.refreshRecoveryRequiresManualStart && h.connectionRefreshRecovery == nil, "original unavailable, no start")
    check(h.wholeConnectionTarget == nil && h.failedConnectionRefreshTarget == t, "failed target retained only for explicit edit")
}
// Original startup refusal is terminal, even when the rollback itself succeeded.
do {
    let (h,t,a,_) = try fresh(); h.startPlan = [.refuse,.refuse]
    h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(3)
    try assertRestored(h,a); check(!h.running && h.refreshRecoveryRequiresManualStart && h.started == ["new","old"], "original synchronous refusal terminal")
}
// Explicit user stops invalidate both settling and restoration timers.
for duringRestore in [false,true] {
    let (h,t,_,_) = try fresh(); h.beginWholeConnectionRefresh(t)
    if duringRestore { Scheduler.shared.advance(1.5); h.stop(reason: "receiver-failure") }
    h.stop(reason: "playback-toggle"); Scheduler.shared.advance(300)
    check(h.connectionRefreshRecovery == nil && h.refreshRecoveryRequiresManualStart && !h.running && h.started == (duringRestore ? ["new"] : []), "stop invalidates queued closures")
}
// Library changes never replace the captured original or resurrect a deleted saved record.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    try h.connectionProfiles.remove(a)
    h.stop(reason: "receiver-failure"); Scheduler.shared.advance(1.5)
    check(h.currentName == "old" && (try! h.connectionProfiles.load().activeID) == nil, "original values restored without resurrecting record")
}
// A newly edited saved record is not a replacement for the original runtime snapshot.
do {
    let (h,t,a,_) = try fresh(); h.beginWholeConnectionRefresh(t); Scheduler.shared.advance(1.5)
    var edited = h.connectionRefreshRecovery!.original.snapshot
    try edited.setDraftPreference("receiverName", "edited library record")
    try h.connectionProfiles.update(a, summary: "", snapshot: edited)
    h.stop(reason: "receiver-failure"); Scheduler.shared.advance(1.5)
    check(h.currentName == "old" && (try! h.connectionProfiles.load().activeID) == nil, "original actual preferences, not edited record")
    check((try! h.connectionProfiles.load().profiles.first { $0.id == a }!.snapshot).matches(edited), "saved record not overwritten by rollback")
}
print("PASS: production refresh coordinator + model/store fixture: preflight, partial apply, six startup failures, native retry, background/call, bounded timeout, rollback failure, cancellation and deleted original")
'''
# The stop extraction includes the closing brace, which completes the fake method.
with tempfile.TemporaryDirectory() as temp:
    main = Path(temp)/'main.swift'
    binary = Path(temp)/'refresh'
    main.write_text(fixture)
    subprocess.run(['swiftc', '-swift-version', '5', str(model), str(queue), str(main), '-o', str(binary)], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=20)
