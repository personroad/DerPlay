#!/usr/bin/env python3
"""Exercise the real generic EasyConn canvas application policy and guard its startup wiring."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
config = (ROOT / 'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
receiver = (ROOT / 'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
output = (ROOT / 'App/Protocols/EasyConn/EasyConnVideoOutput.swift').read_text()
bridge = (ROOT / 'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
ui = (ROOT / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
selection = receiver[receiver.index("final class EasyConnNativeCanvasSelection:"):]
method = config[config.index('    func applyingEasyConnNegotiatedCanvas('):config.index('    /// Head unit IPv4 for CarLife discovery')]

fixture = '''import Foundation
struct ProjectionVideoFormat { let width: Int; let height: Int; let fps: Int }
enum Area: Equatable { case full, cropped }
enum MotorcycleProfile { case easyConnGeneric, automotiveEasyConn }
struct ReceiverConfiguration {
 var width=2016, height=752, maxFPS=60, rawFPS:Int?=nil
 var motorcycleProfile: MotorcycleProfile? = .easyConnGeneric
 var easyConnCanvasPreflightEnabled=true, genericEasyConnMaxFPS=60
 var easyConnResolutionTier: ProjectionConfigurationPolicy.ResolutionTier = .standard
 var usesRequestedFullAreas=false, viewArea:Area = .cropped
 var protocolAreaOverride:Int?=1, localProtocolSafeArea:Int?=1
'''+method+'''}
'''+selection+'''
func check(_ c: ReceiverConfiguration, _ w:Int, _ h:Int, _ fps:Int) {
 precondition(c.width==w && c.height==h && c.maxFPS==fps)
}
let report=ProjectionVideoFormat(width:1072,height:2336,fps:25)
let auto=ReceiverConfiguration().applyingEasyConnNegotiatedCanvas(report)
check(auto,1072,2336,25)
var lowTier=ReceiverConfiguration(); lowTier.easyConnResolutionTier = .low
let lowRaster=lowTier.applyingEasyConnNegotiatedCanvas(.init(width:2560,height:1440,fps:30))
check(lowRaster,1920,1080,30)
var highTier=ReceiverConfiguration(); highTier.easyConnResolutionTier = .high
let highRaster=highTier.applyingEasyConnNegotiatedCanvas(.init(width:2560,height:1440,fps:30))
check(highRaster,3840,2160,30)
precondition(auto.rawFPS==25 && auto.usesRequestedFullAreas && auto.viewArea == .full)
precondition(auto.protocolAreaOverride == nil && auto.localProtocolSafeArea == nil)
var capped=ReceiverConfiguration(); capped.genericEasyConnMaxFPS=30
let cap=capped.applyingEasyConnNegotiatedCanvas(.init(width:1072,height:2336,fps:60))
check(cap,1072,2336,30); precondition(cap.rawFPS==nil)
var autoCap=capped; autoCap.motorcycleProfile = .automotiveEasyConn
let protected=autoCap.applyingEasyConnNegotiatedCanvas(.init(width:1072,height:2336,fps:60))
check(protected,1072,2336,30); precondition(protected.rawFPS==60) // pre-existing automotive policy unchanged
var cases=0
for limit in [30,60] {
 for rate in [-1,0] + Array(1...60) + [61,75,120] {
  var c=ReceiverConfiguration(); c.genericEasyConnMaxFPS=limit
  let r=c.applyingEasyConnNegotiatedCanvas(.init(width:1072,height:2336,fps:rate))
  let selected=min(limit,ProjectionConfigurationPolicy.preferredReportedFPS(rate>0 ? rate:nil,fallback:limit))
  precondition(r.maxFPS==selected && (r.rawFPS ?? r.maxFPS)==selected)
  precondition(r.rawFPS==(rate==selected && (1...60).contains(rate) ? rate:nil))
  cases += 1
 }
}
print("PASS: \\(cases) standard generic selected/serialized FPS cases; automotive policy unchanged")
let unknown=ReceiverConfiguration().applyingEasyConnNegotiatedCanvas(.init(width:1072,height:2336,fps:0))
check(unknown,1072,2336,60); precondition(unknown.rawFPS == nil)
let excessive=ReceiverConfiguration().applyingEasyConnNegotiatedCanvas(.init(width:1072,height:2336,fps:75))
check(excessive,1072,2336,60); precondition(excessive.rawFPS == nil)
for invalid in [(0,2336),(1072,0),(65536,2336),(4096,4096)] {
 let result=ReceiverConfiguration().applyingEasyConnNegotiatedCanvas(.init(width:invalid.0,height:invalid.1,fps:30))
 check(result,2016,752,60); precondition(!result.usesRequestedFullAreas)
}
var manual=ReceiverConfiguration(); manual.easyConnCanvasPreflightEnabled=false
let fixed=manual.applyingEasyConnNegotiatedCanvas(report)
check(fixed,2016,752,60); precondition(!fixed.usesRequestedFullAreas && fixed.protocolAreaOverride==1)
// Both sides commit the same result, and the tier is applied exactly once.
for tier in ProjectionConfigurationPolicy.ResolutionTier.allCases {
 var c=ReceiverConfiguration(); c.easyConnResolutionTier=tier
 let request=ProjectionVideoFormat(width:1080,height:2340,fps:25)
 let expected=c.applyingEasyConnNegotiatedCanvas(request)
 let choice=EasyConnNativeCanvasSelection(c)
 let wire=choice.select(request); let native=choice.commit()
 precondition(wire.width==expected.width && wire.height==expected.height && wire.fps==expected.maxFPS)
 check(native,wire.width,wire.height,wire.fps)
 let late=choice.select(.init(width:1920,height:720,fps:60))
 precondition(late.width==wire.width && late.height==wire.height && late.fps==wire.fps)
 let timeout=EasyConnNativeCanvasSelection(c); let fallback=timeout.commit(); let reply=timeout.select(request)
 check(fallback,reply.width,reply.height,reply.fps); check(fallback,c.width,c.height,c.maxFPS)
}
let fixedChoice=EasyConnNativeCanvasSelection(manual)
let fixedReply=fixedChoice.select(report)
check(fixedChoice.commit(),fixedReply.width,fixedReply.height,fixedReply.fps)
precondition(fixedReply.width==2016 && fixedReply.height==752)
print("PASS: shared startup selection for all quality tiers, manual canvas, timeout and reconnect; no double scaling")
print("PASS: actual generic EasyConn canvas application policy: acknowledged rounded raster, peer FPS, max-FPS cap, unknown/excessive FPS, invalid raster and explicit-canvas protection")
'''
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    source = temp / 'main.swift'
    source.write_text(fixture)
    policy = ROOT / 'Modules/DerPlayCore/Sources/DerPlayCore/ProjectionConfigurationPolicy.swift'
    subprocess.run(['swiftc', '-swift-version', '5', str(policy), str(source), '-o', str(temp/'test')], check=True, timeout=60)
    subprocess.run([str(temp/'test')], check=True, timeout=10)

assert 'func peerGenericVideoReport() -> ProjectionVideoFormat?' in output
assert 'let report = conn.peerVideoReport' in output
assert 'guard !closed, let acknowledgedCanvas else { return nil }' in bridge
assert 'width: acknowledgedCanvas.width, height: acknowledgedCanvas.height' in bridge
assert 'requestedWidth: acknowledgedCanvas.requestedWidth' in bridge[bridge.index('var peerVideoReport:'):bridge.index('var explicitlyRequestedFPS:')]
assert 'result.width = selected.width; result.height = selected.height' in bridge
assert 'if rawGenericCanvas, let select = nativeCanvasSelection' in bridge
assert 'configuration.easyConnCanvasPreflightEnabled' in receiver
assert 'self.awaitEasyConnCanvasPreflight' in receiver
assert 'motorcyclePXC.peerGenericVideoReport()' in receiver
assert 'validPeer != nil && (!waitForInput || inputReport != nil)' in receiver
assert 'let prepared = selection.commit()' in receiver
assert 'nativeCanvasSelection: selection' in receiver
assert 'if nativeCanvasSelection == nil { _ = selection?.commit() }' in receiver
assert 'self.launch(prepared)' not in receiver  # launch is the caller-owned closure, not a hidden side effect
assert 'easyConnCanvasPreflightEnabled = modeControl.selectedSegmentIndex == 1 && autoMatch' in ui
assert 'self.easyConnCanvasPreflightPending = false' in ui
assert 'correctEasyConnCanvasIfNeeded' not in ui
assert 'if let format { self.easyConnCurrentRequest = format }' in ui
print('PASS: acknowledged REQ16-only evidence, bounded startup, same-device auto-match scope, late preference cannot force restart and UI handoff wiring')

assert 'maxFPS: config.rawFPS ?? config.maxFPS' in (ROOT / "App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift").read_text()
