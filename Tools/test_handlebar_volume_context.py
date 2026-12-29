#!/usr/bin/env python3
"""Host handlebar intent-lifetime regression.

The default gate compiles the actual controller with portable Apple API stand-ins,
so the controller's logic runs without claiming AVAudioSession or device behavior.
--static-only is an explicitly weaker inspection for hosts without Swift.
"""
import argparse
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'App/HandlebarBluetoothControl.swift').read_text()
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--static-only', action='store_true')
args = parser.parse_args()

# Verify admission is wired to the real asynchronous boundaries, not just helper logic.
assert 'self.observationID == observationID' in source
assert 'self.volumeContext == eventContext' in source
assert 'self.hasCurrentVolumeContext else { return }' in source
assert source.count('self.volumeWrite?.id == write.id') == 2
assert 'self.canRestoreVolume, self.volumeContext == write.context, write.isFresh' in source
assert 'guard self.canRestoreVolume, self.volumeContext == write.context else { return }' in source
assert 'guard canRestoreVolume, let volumeView' in source
assert 'guard canRestoreVolume, let context = volumeContext' in source
assert 'self.interruptionObservationID == generation' in source
assert 'volumeView != nil && !interrupted && siriProbe == nil && hasCurrentVolumeContext' in source
assert 'if self.canHandleVolumeGesture, let single' in source
assert 'hasCurrentVolumeContext && (!interrupted || siriProbe != nil)' in source
assert 'routeID != route?.uid || volumeContext != context' in source
assert 'if anchor == nil, canRestoreVolume, !waitForGestureBeforeRestore' in source
assert 'guard !interrupted else { return }' in source
assert 'guard interrupted else { return }' in source
assert 'echo.context == HandlebarVolumeContext(audio: audio)' in source
assert 'abs(old - echo.from) < 0.022' in source
assert 'guard gestureGeneration == generation, canHandleVolumeGesture else { return }' in source
print('PASS: callback, delayed write/tap, interruption, echo and restore admission wiring (static)')
if args.static_only:
    raise SystemExit(0)

fixture = r'''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum CarPlayControl: Equatable {
    case knobPrevious, knobNext, select, back, siri, home
}
func CWL(_ text: String) -> String { text }
class UIView {
    var subviews: [UIView] = []
    var isUserInteractionEnabled = true
    var accessibilityElementsHidden = false
    init(frame: CGRect = .zero) {}
    func addSubview(_ view: UIView) { subviews.append(view) }
    func removeFromSuperview() {}
}
class MPVolumeView: UIView {}
class UISlider: UIView {
    enum Event { case touchUpInside }
    func setValue(_ value: Float, animated: Bool) {}
    func sendActions(for event: Event) {}
}
final class NSKeyValueObservation {
    func invalidate() {}
}
struct MockObservationOptions: OptionSet {
    let rawValue: UInt
    static let old = Self(rawValue: 1)
    static let new = Self(rawValue: 2)
}
struct MockVolumeChange {
    let oldValue: Float?
    let newValue: Float?
}
let AVAudioSessionInterruptionTypeKey = "interruption"
final class AVAudioSession {
    enum Port: String { case bluetoothA2DP, bluetoothHFP, builtInSpeaker, builtInMic, carAudio }
    struct PortDescription {
        let uid: String
        let portType: Port
    }
    struct Route {
        var outputs: [PortDescription]
        var inputs: [PortDescription] = []
    }
    enum Category: String { case playback, playAndRecord }
    enum Mode: String { case normal, voiceChat }
    struct CategoryOptions: OptionSet {
        let rawValue: UInt
        static let mixWithOthers = Self(rawValue: 1)
    }
    enum InterruptionType: UInt { case began = 1, ended = 0 }
    static let interruptionNotification = Notification.Name("MockAudioInterruption")
    private static let shared = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { shared }
    var currentRoute = Route(outputs: [])
    var category: Category = .playback
    var mode: Mode = .normal
    var categoryOptions: CategoryOptions = []
    var outputVolume: Float = 0.5
    func observe(_ keyPath: KeyPath<AVAudioSession, Float>,
                 options: MockObservationOptions,
                 changeHandler: @escaping (AVAudioSession, MockVolumeChange) -> Void) -> NSKeyValueObservation {
        NSKeyValueObservation()
    }
}
var submittedVolumeWrites: [Float] = []
func tds_set_system_volume(_ target: Float) -> Bool {
    submittedVolumeWrites.append(target)
    return true
}
'''
actual = '\n'.join(line for line in source.splitlines()
                   if line not in ('import AVFoundation', 'import MediaPlayer', 'import UIKit'))

regression = r'''
extension HandlebarBluetoothControl {
    func verifyVolumeLifetimes() {
        let host = UIView()
        var controls: [CarPlayControl] = []
        onControl = { controls.append($0) }
        let media = AVAudioSession.PortDescription(uid: "same-bt", portType: .bluetoothA2DP)
        let duplex = AVAudioSession.PortDescription(uid: "same-bt", portType: .bluetoothHFP)
        let mic = AVAudioSession.PortDescription(uid: "same-bt-mic", portType: .bluetoothHFP)
        audio.currentRoute = .init(outputs: [media])
        audio.outputVolume = 0.5
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        let initialContext = volumeContext
        precondition(canRestoreVolume && anchor == 0.5)
        audio.outputVolume = 0.625
        volumeChanged(from: 0.5, to: 0.625)
        precondition(submittedVolumeWrites == [0.5])
        precondition(pendingVolumeTap != nil && volumeWrite != nil)
        let staleTap = pendingVolumeTap!.work
        let previousObservation = observationID
        handleInterruption(.ended)
        precondition(pendingVolumeTap != nil && volumeWrite != nil && observationID == previousObservation)

        // No route notification is needed for the immediate write guard to fail closed.
        // The Bluetooth UID itself is unchanged; the negotiated audio domain is different.
        audio.currentRoute = .init(outputs: [duplex], inputs: [mic])
        audio.category = .playAndRecord
        audio.mode = .voiceChat
        audio.outputVolume = 0.75
        precondition(hasCurrentRoute && !hasCurrentVolumeContext && !canRestoreVolume)
        restore(to: 0.5)
        staleTap.perform()
        precondition(submittedVolumeWrites == [0.5] && controls.isEmpty)
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        precondition(volumeContext != initialContext && observationID != previousObservation)
        precondition(volumeWrite == nil && pendingVolumeTap == nil && anchor == 0.75)

        // An observed interruption must retire in-flight writes and taps. Even after ending,
        // a route refresh cannot restore the old anchor or move the new boundary volume.
        audio.outputVolume = 0.625
        volumeChanged(from: 0.75, to: 0.625)
        precondition(volumeWrite != nil && pendingVolumeTap != nil)
        let writesBeforeInterruption = submittedVolumeWrites
        handleInterruption(.began)
        precondition(interrupted && !canRestoreVolume && anchor == nil)
        precondition(volumeWrite == nil && pendingVolumeTap == nil)
        let interruptedObservation = observationID
        handleInterruption(.began)
        precondition(observationID == interruptedObservation)
        audio.outputVolume = 0
        volumeChanged(from: 0.625, to: 0)
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        precondition(submittedVolumeWrites == writesBeforeInterruption && controls.isEmpty)
        handleInterruption(.ended)
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        precondition(anchor == nil && submittedVolumeWrites == writesBeforeInterruption)
        audio.outputVolume = 0.0625
        volumeChanged(from: 0, to: 0.0625)
        precondition(anchor == 0.125 && submittedVolumeWrites.last == 0.125)
        stop()

        // Mapping Siri/Home stays intact. A submitted pre-probe echo is suppressed rather
        // than interpreted as Home, and subsequent probe samples never rewrite volume.
        audio.currentRoute = .init(outputs: [media])
        audio.category = .playback
        audio.mode = .normal
        audio.outputVolume = 0.5
        submittedVolumeWrites = []
        controls = []
        onControl = { [weak self] control in
            controls.append(control)
            if control == .siri { self?.siriRequested() }
        }
        update(volume: true, actions: .siriHome, restoreVolume: true, host: host)
        audio.outputVolume = 0.625
        volumeChanged(from: 0.5, to: 0.625)
        precondition(controls == [.siri] && siriProbe != nil)
        precondition(!canRestoreVolume && volumeWrite == nil && canceledVolumeEcho != nil)
        precondition(submittedVolumeWrites == [0.5])

        // Siri may leave Bluetooth before a queued system write echoes. Rebase the
        // sample on each route, but retain the canceled write for its original domain.
        let speaker = AVAudioSession.PortDescription(uid: "speaker", portType: .builtInSpeaker)
        audio.currentRoute = .init(outputs: [speaker])
        update(volume: true, actions: .siriHome, restoreVolume: true, host: host)
        precondition(!consumeCanceledVolumeEcho(from: 0.625, to: 0.5) && canceledVolumeEcho != nil)
        audio.currentRoute = .init(outputs: [media])
        update(volume: true, actions: .siriHome, restoreVolume: true, host: host)
        precondition(!consumeCanceledVolumeEcho(from: 0.75, to: 0.5) && canceledVolumeEcho != nil)
        audio.outputVolume = 0.5
        sampleSiriVolume(source: "fixture self echo")
        precondition(controls == [.siri] && canceledVolumeEcho == nil)

        // An explicit Siri interaction still supports the existing mapped controls
        // on the same route during the observed interruption, but never restores.
        handleInterruption(.began)
        audio.outputVolume = 0.375
        sampleSiriVolume(source: "fixture same-route Siri Home")
        precondition(controls == [.siri, .home] && submittedVolumeWrites == [0.5])
        handleInterruption(.ended)

        // Moving to a device with identical port type/category but a different UID rebases
        // only the sample. A subsequent explicit transient Siri Home remains available.
        let other = AVAudioSession.PortDescription(uid: "other-bt", portType: .bluetoothA2DP)
        audio.currentRoute = .init(outputs: [other])
        audio.outputVolume = 0.75
        logSiriAudioState()
        sampleSiriVolume(source: "fixture route transition")
        precondition(controls == [.siri, .home])
        audio.outputVolume = 0.625
        sampleSiriVolume(source: "fixture transient Home")
        precondition(controls == [.siri, .home, .home] && submittedVolumeWrites == [0.5])
        stop()

        // Turning restoration off retires the write without turning its echo into Back.
        audio.currentRoute = .init(outputs: [media])
        audio.outputVolume = 0.5
        submittedVolumeWrites = []
        controls = []
        onControl = { controls.append($0) }
        update(volume: true, actions: .confirmBack, restoreVolume: true, host: host)
        audio.outputVolume = 0.625
        volumeChanged(from: 0.5, to: 0.625)
        precondition(controls == [.select] && submittedVolumeWrites == [0.5])
        update(volume: true, actions: .confirmBack, restoreVolume: false, host: host)
        audio.outputVolume = 0.5
        volumeChanged(from: 0.625, to: 0.5)
        precondition(controls == [.select] && canceledVolumeEcho == nil)
        audio.outputVolume = 0.375
        volumeChanged(from: 0.5, to: 0.375)
        precondition(controls == [.select, .back] && submittedVolumeWrites == [0.5])
        stop()

        // A previous custom single may synchronously enter Siri while a second tap
        // is being classified. That second pre-Siri tap may not outlive the transition.
        controls = []
        onControl = { [weak self] control in
            controls.append(control)
            if control == .siri { self?.siriRequested() }
        }
        let custom = Actions(values: [.up: .siri, .doubleUp: .select, .down: .home, .doubleDown: .back])
        update(volume: true, actions: custom, restoreVolume: false, host: host)
        handleVolumeTap(up: true)
        precondition(pendingVolumeTap != nil && controls.isEmpty)
        handleVolumeTap(up: false)
        precondition(siriProbe != nil && pendingVolumeTap == nil && controls == [.siri])
        stop()
        // A vehicle-owned CarAudio route is never a volume gesture source, even
        // with the same BT UID present. Stale taps and writes must fail closed
        // before update() sees the route change; Siri's transient sampler too.
        audio.currentRoute = .init(outputs: [media])
        audio.outputVolume = 0.5
        controls = []
        submittedVolumeWrites = []
        onControl = { controls.append($0) }
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        audio.outputVolume = 0.625
        volumeChanged(from: 0.5, to: 0.625)
        let vehicleStaleTap = pendingVolumeTap!.work
        let writesBeforeCarAudio = submittedVolumeWrites
        let carAudio = AVAudioSession.PortDescription(uid: "car", portType: .carAudio)
        audio.currentRoute = .init(outputs: [media, carAudio])
        precondition(!hasCurrentRoute && !canRestoreVolume && !canHandleVolumeGesture)
        audio.outputVolume = 0.75
        restore(to: 0.5)
        volumeChanged(from: 0.625, to: 0.75)
        vehicleStaleTap.perform()
        precondition(controls.isEmpty && submittedVolumeWrites == writesBeforeCarAudio)
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        precondition(volumeObservation == nil && pendingVolumeTap == nil && volumeView == nil)
        audio.currentRoute = .init(outputs: [carAudio])
        update(volume: true, actions: .navigation, restoreVolume: true, host: host)
        precondition(volumeObservation == nil && submittedVolumeWrites == writesBeforeCarAudio)
        audio.currentRoute = .init(outputs: [media])
        audio.outputVolume = 0.5
        update(volume: true, actions: .siriHome, restoreVolume: false, host: host)
        siriRequested()
        precondition(siriProbe != nil)
        audio.currentRoute = .init(outputs: [carAudio])
        audio.outputVolume = 0.375
        sampleSiriVolume(source: "fixture vehicle volume")
        precondition(siriProbe == nil && controls.isEmpty && submittedVolumeWrites == writesBeforeCarAudio)
        stop()
        print("PASS: CarAudio-only and mixed routes, stale tap/write, Siri route transition isolation")
        print("PASS: actual controller logic; same-UID transition, stale tap/write, paired interruption, Siri echo/rebase/Home, restore toggle and reentrant custom Siri")
    }
}
@main struct Main {
    @MainActor static func main() {
        HandlebarBluetoothControl().verifyVolumeLifetimes()
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    main = path / 'Main.swift'
    main.write_text(fixture + '\n' + actual + '\n' + regression)
    subprocess.run(['swiftc', '-parse-as-library', '-swift-version', '5',
                    str(main), '-o', str(path / 'test')], check=True)
    subprocess.run([str(path / 'test')], check=True)
