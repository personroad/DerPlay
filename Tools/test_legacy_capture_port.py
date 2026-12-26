#!/usr/bin/env python3
"""Exercise the live OpenCfMoto adapter's pinned 552X capture option with real vendor types.
No actual dash/authentication, Apple video encoder or socket connection is claimed.
"""
from pathlib import Path
import subprocess, tempfile, sys
ROOT=Path(__file__).resolve().parents[1]
VENDOR=ROOT/'App/Protocols/EasyConn/Core'
SDK=ROOT/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift'
DRIVER='''import Foundation
import DerPlayEasyConnCore
@main struct Main {
    static func main() {
        precondition(EasyConnPxcBridge.profileOverride(automatic:false, advanced:false) == .legacy)
        precondition(EasyConnPxcBridge.profileOverride(automatic:false, advanced:true) == .nkAdvanced)
        precondition(EasyConnPxcBridge.profileOverride(automatic:true, advanced:true) == nil)
        precondition(EasyConnPxcBridge.profileOverride(automatic:true, advanced:false) == nil)
        var options = LinkOptions()
        let peer = VideoCanvas.rounded(requestedWidth: 1024, requestedHeight: 515, requestedFps: 25)
        precondition(EasyConnPxcBridge.configureLegacyCapture(nil, options: &options) == nil)
        precondition(options.captureCanvas == nil)
        let size = ProjectionCanvas(width: 800, height: 368)!
        let initial = EasyConnPxcBridge.configureLegacyCapture(size, options: &options)
        precondition(initial == VideoCanvas(width: 800, height: 368))
        let result = options.captureCanvas!(peer)
        precondition(result.width == 800 && result.height == 368)
        precondition(result.requestedWidth == 1024 && result.requestedHeight == 515 && result.requestedFps == 25)
        var untouched = LinkOptions()
        untouched.captureCanvas = { _ in VideoCanvas(width: 640, height: 480) }
        precondition(EasyConnPxcBridge.configureLegacyCapture(nil, options: &untouched) == nil)
        precondition(untouched.captureCanvas!(peer) == VideoCanvas(width: 640, height: 480))
        print("PASS: live legacy capture adapter keeps peer request metadata; nil preserves existing options; explicit 800x368 override")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp); main=work/'Main.swift';main.write_text(DRIVER)
    subprocess.run(['swift','build','--package-path',str(VENDOR),'--jobs','4'],check=True)
    binpath=Path(subprocess.check_output(['swift','build','--package-path',str(VENDOR),'--show-bin-path'],text=True).strip())
    sources=[ROOT/'Tools/EasyConnBridgeTypecheckStubs.swift',ROOT/'App/Protocols/EasyConn/EasyConnDiscoveryTransport.swift',ROOT/'App/Protocols/EasyConn/EasyConnPxcBridge.swift', ROOT/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift', SDK,
             ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift',
             ROOT/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift']
    if sys.platform=='darwin':
        sources.extend([ROOT/'App/Protocols/EasyConn/EasyConnHuidSigner.swift', ROOT/'Tools/EasyConnNetServiceSmokeStub.swift'])
    subprocess.run(['swiftc','-swift-version','5','-I',str(binpath/'Modules'),*map(str,sorted((binpath/'DerPlayEasyConnCore.build').glob('*.o'))),*map(str,sources),str(main),'-o',str(work/'test')],check=True)
    subprocess.run([str(work/'test')],check=True)
