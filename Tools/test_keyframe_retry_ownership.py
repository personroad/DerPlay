#!/usr/bin/env python3
"""Execute the actual host retry function with a deterministic scheduler."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
start = source.index('    private func sendKeyFrameRequest(to previous:')
end = source.index('    private func sendLegacyKeyFrameRequest()', start)
function = source[start:end]
fixture = r'''
import Foundation
protocol ReceiverMediaSession: AnyObject {
    var hasEventChannel: Bool { get }
    var videoSourceActive: Bool { get }
    var outputVideoSourceID: UUID? { get }
    var videoSourceID: UUID? { get }
}
protocol ReceiverSecondaryDisplayMedia: ReceiverMediaSession { var externalMapEnabled: Bool { get } }
final class Media: ReceiverMediaSession {
    let hasEventChannel = true, videoSourceActive = true
    let outputVideoSourceID: UUID? = UUID(), videoSourceID: UUID? = UUID()
}
final class Scheduler {
    var callbacks: [() -> Void] = []
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { callbacks.append(execute) }
    func fire() { let work = callbacks; callbacks.removeAll(); work.forEach { $0() } }
}
final class Host {
    struct Recovery { var pendingSince: UInt64? = 1; var lastAttemptUptime: UInt64? }
    struct State { var media: (any ReceiverMediaSession)? }
    struct Manager { var sessionValues: [State] }
    struct Source { var currentSource: UUID? }
    let queue = Scheduler(), generation = UUID(), usesKoveVideoLifecycle = true
    var keyFrameRecovery = Recovery(), sends: UInt64 = 0
    var sessionManager: Manager, koveVideoSource: Source
    init(_ media: Media) { sessionManager = Manager(sessionValues: [State(media: media)]); koveVideoSource = Source(currentSource: media.outputVideoSourceID) }
    func attemptKeyFrameRequest(to media: any ReceiverMediaSession) -> Bool { sends += 1; keyFrameRecovery.lastAttemptUptime = sends; return true }
    func sendLegacyKeyFrameRequest() { fatalError() }
    func request() { sendKeyFrameRequest() }
''' + function + r'''
}
let media = Media(), host = Host(media)
host.request(); host.request()
precondition(host.sends == 2 && host.queue.callbacks.count == 2)
host.queue.fire()
precondition(host.sends == 3 && host.queue.callbacks.count == 1, "superseded timer sent a duplicate request")
host.keyFrameRecovery.pendingSince = nil
host.queue.fire()
precondition(host.sends == 3 && host.queue.callbacks.isEmpty)
let retired = Host(Media())
retired.request()
retired.sessionManager.sessionValues.removeAll()
retired.queue.fire()
precondition(retired.sends == 1 && retired.queue.callbacks.isEmpty, "retired session retried")
let switched = Host(Media())
switched.request()
switched.koveVideoSource.currentSource = UUID()
switched.queue.fire()
precondition(switched.sends == 1 && switched.queue.callbacks.isEmpty, "replaced source retried")
print("PASS actual host retry: superseded, completed, retired and replaced requests rejected")
'''
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    (p / 'main.swift').write_text(fixture)
    subprocess.run(['swiftc', '-swift-version', '5', '-warnings-as-errors', str(p/'main.swift'), '-o', str(p/'test')], check=True)
    subprocess.run([str(p/'test')], check=True)
