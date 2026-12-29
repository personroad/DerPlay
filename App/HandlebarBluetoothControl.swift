// SPDX-License-Identifier: AGPL-3.0-only
// The volume-channel mapping was contributed by XiAn-JackMa in CarWithin #103.
import AVFoundation
import MediaPlayer
import UIKit

/// Volume can refer to a different audio domain even when a Bluetooth UID is unchanged
/// (for example, media versus a duplex route). Never carry write/tap intent across domains.
private struct HandlebarVolumeContext: Equatable, Sendable {
    struct Port: Equatable, Sendable {
        let uid: String
        let type: String
    }

    let outputs: [Port]
    let inputs: [Port]
    let category: String
    let mode: String
    let categoryOptions: UInt

    init(audio: AVAudioSession) {
        let route = audio.currentRoute
        outputs = route.outputs.map { Port(uid: $0.uid, type: $0.portType.rawValue) }
        inputs = route.inputs.map { Port(uid: $0.uid, type: $0.portType.rawValue) }
        category = audio.category.rawValue
        mode = audio.mode.rawValue
        categoryOptions = audio.categoryOptions.rawValue
    }
}

/// NotificationCenter owns its block token until removal, even if the controller dies.
private final class HandlebarInterruptionObservation {
    let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}

@MainActor
final class HandlebarBluetoothControl {
    enum Mapping: Int, CaseIterable {
        case navigation = 0
        case siriHome = 2
        case custom = 3

        var title: String {
            switch self {
            case .navigation: CWL("经典")
            case .siriHome: CWL("Siri＋主页")
            case .custom: CWL("自定义")
            }
        }
    }

    enum Gesture: String, CaseIterable {
        case up, down, doubleUp, doubleDown

        var title: String {
            switch self {
            case .up: CWL("音量＋")
            case .down: CWL("音量－")
            case .doubleUp: CWL("双击音量＋")
            case .doubleDown: CWL("双击音量－")
            }
        }
    }

    struct Actions: Equatable {
        var values: [Gesture: CarPlayControl]
        static let navigation = Self(values: [.up: .knobPrevious, .down: .knobNext, .doubleUp: .select, .doubleDown: .back])
        static let siriHome = Self(values: [.up: .siri, .down: .home])
        static let confirmBack = Self(values: [.up: .select, .down: .back])
    }

    var onControl: ((CarPlayControl) -> Void)?
    var onLog: ((String) -> Void)?

    private struct VolumeWrite {
        let id = UUID()
        let from: Float
        let target: Float
        let context: HandlebarVolumeContext
        let echoDeadline = ProcessInfo.processInfo.systemUptime + 0.4

        var isFresh: Bool { ProcessInfo.processInfo.systemUptime < echoDeadline }

        func matches(from old: Float, to new: Float) -> Bool {
            isFresh && (target > from) == (new > old) && abs(new - target) < 0.022
        }
    }

    private let audio = AVAudioSession.sharedInstance()
    private var routeID: String?
    private var volumeContext: HandlebarVolumeContext?
    private var observationID = UUID()
    private var interruptionObservation: HandlebarInterruptionObservation?
    private var interruptionObservationID = UUID()
    private var interrupted = false
    private var volumeView: MPVolumeView?
    private var anchor: Float?
    private var waitForGestureBeforeRestore = false
    private var volumeWrite: VolumeWrite?
    private var canceledVolumeEcho: VolumeWrite?
    private let boundaryStep: Float = 0.125
    private var volumeObservation: NSKeyValueObservation?
    private var siriProbe: Timer?
    private var siriProbeID = UUID()
    private var siriProbeDeadline: TimeInterval = 0
    private var lastVolumeSample: Float?
    private var lastAudioState: String?
    private var lastSiriVolumeContext: HandlebarVolumeContext?
    private var actions: Actions = .navigation
    private var gestureGeneration = UUID()
    private var pendingVolumeTap: (id: UUID, up: Bool, work: DispatchWorkItem)?

    func update(volume: Bool, actions: Actions, restoreVolume: Bool, host: UIView) {
        if self.actions != actions {
            invalidateVolumeGestures()
            self.actions = actions
        }
        // CarAudio belongs to the system/vehicle audio domain, even if a
        // Bluetooth port is simultaneously present. It is never a handlebar gesture source.
        guard volume, !hasCarAudioOutput else { stop(); return }
        observeInterruptionIfNeeded()
        let outputs = audio.currentRoute.outputs
        let route = outputs.first { $0.portType == .bluetoothA2DP || $0.portType == .bluetoothHFP }
        let context = HandlebarVolumeContext(audio: audio)
        if route == nil, siriProbe != nil {
            clearVolumeRestore()
            invalidateVolumeIntents(preserveWriteEcho: true)
            volumeContext = nil
            logSiriAudioState()
            return
        }
        if routeID != route?.uid || volumeContext != context {
            if siriProbe != nil {
                clearVolumeRestore()
                invalidateVolumeIntents(preserveWriteEcho: true)
                lastVolumeSample = audio.outputVolume
            } else {
                resetVolumeTracking()
            }
            routeID = route?.uid
            volumeContext = context
        }
        guard routeID != nil else { return }

        observeVolumeIfNeeded()
        guard restoreVolume else {
            clearVolumeRestore()
            return
        }
        if volumeView == nil {
            let view = MPVolumeView(frame: CGRect(x: -300, y: -300, width: 120, height: 30))
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            host.addSubview(view)
            volumeView = view
        }
        if anchor == nil, canRestoreVolume, !waitForGestureBeforeRestore {
            let current = audio.outputVolume
            anchor = interiorVolume(current)
            if let anchor, anchor != current { restore(to: anchor) }
        }
    }

    private func observeVolumeIfNeeded() {
        if volumeObservation == nil {
            let observationID = UUID()
            self.observationID = observationID
            volumeObservation = audio.observe(\.outputVolume, options: [.old, .new]) { [weak self] session, change in
                guard let old = change.oldValue, let new = change.newValue, abs(new - old) > 0.004 else { return }
                let eventContext = HandlebarVolumeContext(audio: session)
                DispatchQueue.main.async {
                    guard let self, self.observationID == observationID,
                          self.hasCurrentRoute || self.siriProbe != nil else { return }
                    if self.siriProbe != nil {
                        // Polling and KVO can report the same change. Sample the live value once.
                        self.logSiriAudioState()
                        self.sampleSiriVolume(source: "KVO")
                    } else {
                        guard !self.interrupted, self.volumeContext == eventContext,
                              self.hasCurrentVolumeContext else { return }
                        self.volumeChanged(from: old, to: new)
                    }
                }
            }
        }
    }

    private func observeInterruptionIfNeeded() {
        guard interruptionObservation == nil else { return }
        let generation = UUID()
        interruptionObservationID = generation
        let token = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                            object: nil, queue: nil) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.interruptionObservationID == generation else { return }
                self.handleInterruption(type)
            }
        }
        interruptionObservation = HandlebarInterruptionObservation(token)
    }

    private func handleInterruption(_ type: AVAudioSession.InterruptionType) {
        switch type {
        case .began:
            guard !interrupted else { return }
            interrupted = true
        case .ended:
            guard interrupted else { return }
            interrupted = false
        @unknown default: return
        }
        // Never resume a pre-interruption write. Re-establish an anchor from the
        // next admitted gesture instead of changing phone/Siri's current volume.
        invalidateVolumeIntents(preserveWriteEcho: true)
        invalidateVolumeObservation()
        lastVolumeSample = audio.outputVolume
        if routeID != nil { observeVolumeIfNeeded() }
    }

    /// Retain the already-enabled Bluetooth listener through Siri's temporary audio changes.
    func siriRequested() {
        guard volumeObservation != nil, hasCurrentRoute else { return }
        invalidateVolumeIntents(preserveWriteEcho: true)
        siriProbeDeadline = ProcessInfo.processInfo.systemUptime + 15
        lastVolumeSample = audio.outputVolume
        lastAudioState = nil
        logSiriAudioState()
        guard siriProbe == nil else { return }
        let probeID = UUID()
        siriProbeID = probeID
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] timer in
            // This timer is registered only on RunLoop.main. The synchronous
            // actor hop avoids accumulating queued sampling tasks.
            let active = MainActor.assumeIsolated {
                guard let self, self.siriProbeID == probeID, self.siriProbe != nil else { return false }
                self.pollSiriVolume()
                return true
            }
            if !active { timer.invalidate() }
        }
        siriProbe = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func pollSiriVolume() {
        guard ProcessInfo.processInfo.systemUptime < siriProbeDeadline else {
            endSiriProbe()
            if !hasCurrentRoute { resetVolumeTracking() }
            return
        }
        logSiriAudioState()
        sampleSiriVolume(source: "采样")
    }

    private func endSiriProbe() {
        siriProbeID = UUID()
        siriProbe?.invalidate()
        siriProbe = nil
        lastAudioState = nil
        lastVolumeSample = nil
        lastSiriVolumeContext = nil
    }

    private func logSiriAudioState() {
        let context = HandlebarVolumeContext(audio: audio)
        if lastSiriVolumeContext != context {
            // A new device may expose the same category/port types but a different volume.
            // That new domain's initial sample is not a vehicle button press.
            lastSiriVolumeContext = context
            lastVolumeSample = audio.outputVolume
        }
        let route = audio.currentRoute
        let output = route.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        let input = route.inputs.map { $0.portType.rawValue }.joined(separator: ",")
        let state = "输出=\(output) 输入=\(input) 类别=\(audio.category.rawValue) 模式=\(audio.mode.rawValue)"
        guard state != lastAudioState else { return }
        lastAudioState = state
        let volume = audio.outputVolume
        lastVolumeSample = volume
        onLog?("Siri 车把音频：\(state)，音量 \(volumePercent(volume))%")
    }

    private func sampleSiriVolume(source: String) {
        guard !hasCarAudioOutput else { stop(); return }
        let current = audio.outputVolume
        guard let old = lastVolumeSample else { lastVolumeSample = current; return }
        guard abs(current - old) > 0.004 else { return }
        lastVolumeSample = current
        if consumeCanceledVolumeEcho(from: old, to: current) { return }
        // On the transient route, don't rewrite Siri's volume or dispatch unrelated controls.
        if !hasCurrentVolumeContext {
            onLog?("Siri 车把音量变化（\(source)）：\(volumePercent(old))% → \(volumePercent(current))%，临时路由")
            let control = actions.values[current > old ? .up : .down]
            if control == .home || control == .back, let control { onControl?(control) }
            return
        }
        if volumeWrite?.matches(from: old, to: current) != true {
            onLog?("Siri 车把音量变化（\(source)）：\(volumePercent(old))% → \(volumePercent(current))%")
        }
        volumeChanged(from: old, to: current)
    }

    private func volumePercent(_ value: Float) -> Int {
        Int((100 * value).rounded())
    }

    func stop() {
        resetVolumeTracking()
        interruptionObservationID = UUID()
        interruptionObservation = nil
        interrupted = false
        waitForGestureBeforeRestore = false
    }

    private func resetVolumeTracking() {
        endSiriProbe()
        routeID = nil
        volumeContext = nil
        clearVolumeRestore()
        invalidateVolumeObservation()
        invalidateVolumeIntents()
    }

    private func invalidateVolumeObservation() {
        observationID = UUID()
        volumeObservation?.invalidate()
        volumeObservation = nil
    }

    private func invalidateVolumeIntents(preserveWriteEcho: Bool = false) {
        anchor = nil
        if preserveWriteEcho {
            waitForGestureBeforeRestore = true
            // A write already submitted to iOS may still echo back after Siri or a phone
            // interruption starts. Suppress only its matching, short-lived same-domain echo.
            if let volumeWrite { canceledVolumeEcho = volumeWrite }
        } else {
            canceledVolumeEcho = nil
        }
        volumeWrite = nil
        invalidateVolumeGestures()
    }

    private func invalidateVolumeGestures() {
        gestureGeneration = UUID()
        pendingVolumeTap?.work.cancel()
        pendingVolumeTap = nil
    }

    private var hasCarAudioOutput: Bool {
        audio.currentRoute.outputs.contains { $0.portType == .carAudio }
    }

    private var hasCurrentRoute: Bool {
        guard !hasCarAudioOutput, let routeID else { return false }
        return audio.currentRoute.outputs.contains { $0.uid == routeID }
    }

    private var hasCurrentVolumeContext: Bool {
        hasCurrentRoute && volumeContext == HandlebarVolumeContext(audio: audio)
    }

    private var canRestoreVolume: Bool {
        volumeView != nil && !interrupted && siriProbe == nil && hasCurrentVolumeContext
    }

    private var canHandleVolumeGesture: Bool {
        // An explicit Siri probe is also how a user exits Siri with the existing
        // mapped controls. Preserve those controls on the current domain without
        // permitting any volume write; ordinary interruptions admit no gestures.
        hasCurrentVolumeContext && (!interrupted || siriProbe != nil)
    }

    private func clearVolumeRestore() {
        anchor = nil
        if let volumeWrite { canceledVolumeEcho = volumeWrite }
        volumeWrite = nil
        volumeView?.removeFromSuperview()
        volumeView = nil
    }

    private func interiorVolume(_ value: Float) -> Float {
        if value <= 0.004 { return boundaryStep }
        if value >= 0.996 { return 1 - boundaryStep }
        return value
    }

    private func volumeChanged(from old: Float, to new: Float) {
        guard canHandleVolumeGesture else { return }
        if consumeCanceledVolumeEcho(from: old, to: new) { return }
        if let write = volumeWrite, write.matches(from: old, to: new) {
            anchor = new
            volumeWrite = nil
            return
        }
        if canRestoreVolume {
            waitForGestureBeforeRestore = false
            if anchor == nil { anchor = interiorVolume(old) }
            if let anchor { restore(to: anchor) }
        }
        handleVolumeTap(up: new > old)
    }

    private func restore(to target: Float) {
        guard canRestoreVolume, let context = volumeContext else { return }
        let current = audio.outputVolume
        guard abs(current - target) > 0.004 else { return }
        let write = VolumeWrite(from: current, target: target, context: context)
        volumeWrite = write
        if !tds_set_system_volume(target) {
            writeThroughVolumeView(target)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.volumeWrite?.id == write.id else { return }
            guard self.canRestoreVolume, self.volumeContext == write.context, write.isFresh else {
                self.volumeWrite = nil
                return
            }
            if abs(self.audio.outputVolume - target) >= 0.022 {
                self.writeThroughVolumeView(target)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                guard let self, self.volumeWrite?.id == write.id else { return }
                self.volumeWrite = nil
                guard self.canRestoreVolume, self.volumeContext == write.context else { return }
                if abs(self.audio.outputVolume - target) >= 0.022 {
                    self.onLog?("车把音量键：系统未应用音量拨回")
                }
            }
        }
    }

    private func consumeCanceledVolumeEcho(from old: Float, to new: Float) -> Bool {
        guard let echo = canceledVolumeEcho else { return false }
        guard echo.isFresh else {
            canceledVolumeEcho = nil
            return false
        }
        // A short Siri route detour must not discard an echo still due on the original
        // domain. Check that both endpoints match before swallowing a user volume event.
        guard echo.context == HandlebarVolumeContext(audio: audio),
              abs(old - echo.from) < 0.022, echo.matches(from: old, to: new) else { return false }
        canceledVolumeEcho = nil
        return true
    }

    private func writeThroughVolumeView(_ target: Float) {
        guard canRestoreVolume, let volumeView, let slider = findSlider(in: volumeView) else { return }
        slider.setValue(target, animated: false)
        slider.sendActions(for: .touchUpInside)
    }

    private func findSlider(in view: UIView) -> UISlider? {
        (view as? UISlider) ?? view.subviews.lazy.compactMap { self.findSlider(in: $0) }.first
    }

    private func handleVolumeTap(up: Bool) {
        let single = actions.values[up ? .up : .down]
        let double = actions.values[up ? .doubleUp : .doubleDown]
        if let previous = pendingVolumeTap {
            previous.work.cancel()
            pendingVolumeTap = nil
            if previous.up == up, let double {
                onControl?(double)
                return
            }
            if let previousSingle = actions.values[previous.up ? .up : .down] {
                let generation = gestureGeneration
                onControl?(previousSingle)
                // The callback can enter Siri, stop the controller or change mappings.
                guard gestureGeneration == generation, canHandleVolumeGesture else { return }
            }
        }
        guard double != nil else {
            if let single { onControl?(single) }
            return
        }
        let id = UUID()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingVolumeTap?.id == id else { return }
            self.pendingVolumeTap = nil
            if self.canHandleVolumeGesture, let single { self.onControl?(single) }
        }
        pendingVolumeTap = (id, up, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }
}
