#!/usr/bin/env python3
"""Actual native configuration policy and CarLife preflight selection on portable Swift.
Network/Apple runtime still needs physical acceptance. Never claim orientation from INIT.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
c=(r/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
n=(r/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
u=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
h=(r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
method=c[c.index('    func applyingCarLifeRequest('):c.index('    /// Apply only an acknowledged EasyConn capture canvas')]
fixture='''import Foundation
struct ProjectionVideoFormat { let width:Int; let height:Int; let fps:Int }
enum Area:Equatable { case full, cropped }
struct ReceiverConfiguration {
 var width=1920,height=1080,maxFPS=30,rawFPS:Int?=nil
 var carLifeEnabled=true,carLifePreflightEnabled=true,carLifeAutomaticRaster=true,carLifeAutomaticFPS=true
 var carLifeCanvasDirection:ProjectionConfigurationPolicy.CarLifeCanvasDirection = .report
 var carLifeResolutionTier:ProjectionConfigurationPolicy.ResolutionTier = .standard
 var usesRequestedFullAreas=false,viewArea:Area = .cropped,protocolAreaOverride:Int?=1,localProtocolSafeArea:Int?=1
'''+method+'''}
let report=ProjectionVideoFormat(width:1080,height:2210,fps:60)
var conf=ReceiverConfiguration()
func check(_ c:ReceiverConfiguration,_ w:Int,_ h:Int,_ fps:Int) {
 precondition(c.width==w && c.height==h && c.maxFPS==fps)
}
let portrait=conf.applyingCarLifeRequest(report)
check(portrait,1080,2210,60)
conf.carLifeResolutionTier = .low
check(conf.applyingCarLifeRequest(.init(width:2560,height:1440,fps:60)),1920,1080,60)
conf.carLifeResolutionTier = .high
check(conf.applyingCarLifeRequest(.init(width:2560,height:1440,fps:60)),3840,2160,60)
conf.carLifeResolutionTier = .standard
precondition(portrait.usesRequestedFullAreas && portrait.viewArea == .full && portrait.protocolAreaOverride == nil && portrait.localProtocolSafeArea == nil && portrait.rawFPS == 60)
conf.carLifeCanvasDirection = .landscape
check(conf.applyingCarLifeRequest(report),2210,1080,60)
precondition(report.width==1080 && report.height==2210)
check(conf.applyingCarLifeRequest(.init(width:2210,height:1080,fps:24)),2210,1080,24)
conf.carLifeCanvasDirection = .portrait
check(conf.applyingCarLifeRequest(.init(width:2210,height:1080,fps:24)),1080,2210,24)
for fps in [-1,0] { check(conf.applyingCarLifeRequest(.init(width:1080,height:2210,fps:fps)),1080,2210,30) }
for invalid in [(0,2210),(1,2210),(65536,2210),(65535,65535)] {
 check(conf.applyingCarLifeRequest(.init(width:invalid.0,height:invalid.1,fps:60)),1920,1080,60)
}
conf.carLifeAutomaticRaster=false
let fixed=conf.applyingCarLifeRequest(report)
check(fixed,1920,1080,60);precondition(fixed.viewArea == .cropped && fixed.protocolAreaOverride==1)
conf.carLifeAutomaticFPS=false
check(conf.applyingCarLifeRequest(report),1920,1080,30)
conf.carLifeAutomaticRaster=true;conf.carLifeAutomaticFPS=true;conf.carLifeEnabled=false
check(conf.applyingCarLifeRequest(report),1920,1080,30)
conf.carLifeEnabled=true;conf.carLifePreflightEnabled=false
check(conf.applyingCarLifeRequest(report),1920,1080,30)
print("PASS: real preflight selection method, explicit orientation, unmodified raw report, portrait/manual/no-report/other-mode protection")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture)
 policy=r/'Modules/DerPlayCore/Sources/DerPlayCore/ProjectionConfigurationPolicy.swift'
 subprocess.run(['swiftc','-swift-version','5',str(policy),str(p),'-o',str(Path(d)/'test')],check=True)
 subprocess.run([str(Path(d)/'test')],check=True)
# Host wiring and lifecycle are source assertions, not a simulated Apple session.
start=n[n.index('if configuration.carLifePreflightEnabled && configuration.carLifeEnabled'):n.index('private func startEasyConnOutput')]
assert start.index('startCarLifeOutput') < start.index('onInitialVideoCommitted:') < start.index('launch(chosen)')
assert start.index('preparedCallback?(chosen)') < start.index('launch(chosen)')
assert 'guard let self, self.runtime.isCurrent(run)' in start
assert 'configuration.carLifeEnabled && !carLifeAlreadyStarted' in n
assert 'self.callbacks.prepareInitialVideo = nil; self.callbacks.onInitialVideoCommitted = nil' in h
assert 'carLifePreflightEnabled = config.carLifeEnabled && modeControl.selectedSegmentIndex == 1' in u
# Preserve the shared browser/CarLife/fallback precedence.
assert 'var live = browserPreparedConfiguration ?? self.carLifePreparedConfiguration ?? config; live.port = port' in u
assert 'config.carLifePreflightEnabled = config.carLifeEnabled && modeControl.selectedSegmentIndex == 1 &&\n            (config.carLifeAutomaticRaster || config.carLifeAutomaticFPS)' in u
assert 'receiver.onCarLifePreparedConfiguration = nil' in u
assert 'carLifeSourceRecoveryAttempted = true' in u and 'carLifeSourceRecoveryAttempted = false' in u
print('PASS: preflight run lifetime, one queued-reply commit, listener/UI config handoff, ordinary same-device scope (source wiring only)')
