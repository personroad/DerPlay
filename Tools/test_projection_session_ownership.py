#!/usr/bin/env python3
"""Run the real shared session owner against a recording AVAudioSession double."""
from pathlib import Path
import tempfile, subprocess
root=Path(__file__).resolve().parents[1]
source=(root/'App/ProjectionAudioSession.swift').read_text().replace('#if os(iOS)','#if true').replace('import AVFoundation','')
fixture=r'''
import Foundation
final class AVAudioSession {
    enum Category { case ambient, playback, playAndRecord }
    enum Mode { case `default` }
    struct CategoryOptions: OptionSet { let rawValue:Int
        static let mixWithOthers=Self(rawValue:1),allowBluetoothA2DP=Self(rawValue:2),allowBluetooth=Self(rawValue:4),allowBluetoothHFP=Self(rawValue:4)
    }
    struct SetActiveOptions: OptionSet { let rawValue:Int; static let notifyOthersOnDeactivation=Self(rawValue:1) }
    enum PortOverride { case none }
    enum Failure:Error { case activation }
    static let instance=AVAudioSession();static func sharedInstance()->AVAudioSession{instance}
    var category=Category.ambient,mode=Mode.default,categoryOptions=CategoryOptions(),calls:[Bool]=[],fail=false
    func setCategory(_ category:Category,mode:Mode,options:CategoryOptions)throws{self.category=category;self.mode=mode;categoryOptions=options}
    func setActive(_ active:Bool,options:SetActiveOptions=[])throws{calls.append(active);if fail{throw Failure.activation}}
    func overrideOutputAudioPort(_ port:PortOverride)throws{}
}
'''
tests=r'''
let s=AVAudioSession.sharedInstance()
ProjectionAudioSession.renderQueue.sync {
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls.isEmpty) // browser-only teardown
    ProjectionAudioSession.streamDidStart();ProjectionAudioSession.streamDidStop()
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls.isEmpty) // suppressed native stream never activated
    s.fail=true
    do{_ = try ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:false,holdsBackgroundAudioSession:false);preconditionFailure()}catch{}
    s.fail=false
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == [true]) // failed activation owns nothing
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:true,holdsBackgroundAudioSession:true)
    ProjectionAudioSession.streamDidStart()
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == [true,true]) // another live stream
    ProjectionAudioSession.streamDidStop()
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{true})
    precondition(s.calls == [true,true]) // auxiliary owner still held
    ProjectionAudioSession.deactivateSessionIfIdle(holdsBackgroundAudioSession:{false})
    precondition(s.calls == [true,true,false])
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:false,holdsBackgroundAudioSession:false)
    precondition(!s.categoryOptions.contains(.allowBluetooth)) // HFP released after delayed auxiliary teardown
    precondition(s.category == .playback) // owner-created duplex retired after the full session
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == [true,true,false,true,false]) // exactly one owned release
    // An existing host duplex session is not projection-owned and must not be demoted.
    s.category = .playAndRecord; s.categoryOptions = [.allowBluetooth]
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:true,holdsBackgroundAudioSession:false)
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:false,holdsBackgroundAudioSession:false)
    precondition(s.category == .playAndRecord && s.categoryOptions.contains(.allowBluetooth))
    // Voice capture must own the route through concurrent playback and idle teardown.
    let a = UUID(), b = UUID()
    ProjectionAudioSession.beginSystemCapture(owner:a)
    ProjectionAudioSession.beginSystemCapture(owner:b)
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:false,holdsBackgroundAudioSession:false)
    precondition(s.category == .playAndRecord && s.categoryOptions.contains(.allowBluetooth))
    let before = s.calls
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == before)
    ProjectionAudioSession.endSystemCapture(owner:a)
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == before)
    ProjectionAudioSession.endSystemCapture(owner:b)
    ProjectionAudioSession.deactivateSessionIfIdle(releaseSpeakerOverride:true,holdsBackgroundAudioSession:{false})
    precondition(s.calls == before + [false])
}
let c = UUID()
ProjectionAudioSession.renderQueue.sync {
    ProjectionAudioSession.beginSystemCapture(owner:c)
    _ = try! ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone:true,holdsBackgroundAudioSession:false)
}
ProjectionAudioSession.endMediaSession(holdsBackgroundAudioSession:{false})
ProjectionAudioSession.renderQueue.sync {
    let before = s.calls
    ProjectionAudioSession.endSystemCapture(owner:c)
    precondition(s.calls == before + [false])
    ProjectionAudioSession.endSystemCapture(owner:c)
    precondition(s.calls == before + [false])
}
print("PASS: actual session owner, browser-only/suppressed/failed activation, shared leases, delayed HFP retirement")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture+source+tests)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(tmp)/'test')],check=True)
    subprocess.run([str(Path(tmp)/'test')],check=True)
