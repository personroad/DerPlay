#!/usr/bin/env python3
"""Actual Foundation plist transformation, static connection gating; no device claim."""
from pathlib import Path
import subprocess,tempfile,shutil
r=Path(__file__).resolve().parents[1]
control=(r/'App/Protocols/CarPlay/Session/CarPlayControlSession.swift').read_text()
config=(r/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
assert 'nativeRectangularOutputRequested && viewArea.isFull && protocolAreaOverride == nil' in config
assert 'localProtocolSafeArea == nil && !externalMapEnabled' in config
assert 'allowsNativeCornerMasks && !hasVerifiedInfo && initialFeatures.contains("cornerMasks")' in control
assert 'nativeCornerInfo = candidate' in control and 'let baseline = try (nativeCornerInfo ?? makeInfo())' in control
assert control.index('let baseReply = try self.media!.setup(request.body)') < control.index('nativeCornerInfo = candidate')
assert 'topLeftCornerMask' in control and 'data.count <= 262_144' in control
assert 'CGImageSourceCreateImageAtIndex(source, 0, nil) != nil' in control
assert 'nativeCornerMaskPNG = nil' in control and 'not applied to rectangular output' in control
if not shutil.which('swiftc'):
    raise SystemExit('swiftc required for native corner policy test')
fixture=r'''
import Foundation
func pack(_ p: [String:Any]) throws -> Data { try PropertyListSerialization.data(fromPropertyList:p,format:.binary,options:0) }
func unpack(_ p: Data) throws -> [String:Any] { try PropertyListSerialization.propertyList(from:p,format:nil) as! [String:Any] }
func check(_ value: Bool, _ message: String) { precondition(value,message) }
let base: [String:Any] = ["originXPixels":0,"originYPixels":0,"widthPixels":1280,"heightPixels":720]
var safe=base; safe["drawUIOutsideSafeArea"]=true
var view=base; view["safeArea"]=safe; view["viewAreaStatusBarEdge"]=2
let info=CarPlayInfo.build(.init(width:1280,height:720,widthPhysicalMM:160,maxFPS:60,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:true,oemIconPNG:nil,oemIconLabel:"fixture",view:view))
let baseline=try pack(info)
let accepted=try NativeCornerMaskPolicy.declaration(from:baseline)!
var expected=info; var displays=expected["displays"] as! [[String:Any]]
var views=displays[0]["viewAreas"] as! [[String:Any]]; views[0].removeValue(forKey:"safeArea")
displays[0]["viewAreas"]=views; displays[0]["cornerMasks"]=true; expected["displays"]=displays
check(NSDictionary(dictionary:expected).isEqual(to:try unpack(accepted)),"only the two expected mutations")
for field in ["originXPixels","originYPixels","widthPixels","heightPixels","drawUIOutsideSafeArea"] {
 var bad=info; var ds=bad["displays"] as! [[String:Any]]; var vs=ds[0]["viewAreas"] as! [[String:Any]]
 var ss=vs[0]["safeArea"] as! [String:Any]; ss[field]=field == "drawUIOutsideSafeArea" ? false as Any : 1 as Any
 vs[0]["safeArea"]=ss; ds[0]["viewAreas"]=vs; bad["displays"]=ds
 check(try NativeCornerMaskPolicy.declaration(from:pack(bad)) == nil,"reject nonfull safe rectangle")
}
var bad=info; var ds=bad["displays"] as! [[String:Any]]; var vs=ds[0]["viewAreas"] as! [[String:Any]]
vs[0]["widthPixels"]=1000; ds[0]["viewAreas"]=vs; bad["displays"]=ds
check(try NativeCornerMaskPolicy.declaration(from:pack(bad)) == nil,"reject nonfull view")
bad=info; ds=bad["displays"] as! [[String:Any]]; bad["displays"]=ds+ds
check(try NativeCornerMaskPolicy.declaration(from:pack(bad)) == nil,"reject multiple displays")
check(NativeCornerMaskPolicy.initialFeatures(try pack(["features":["hevc","cornerMasks"]])) == ["hevc","cornerMasks"],"offer")
check(NativeCornerMaskPolicy.initialFeatures(try pack(["streams":[]])) == nil,"not initial setup")
check(NativeCornerMaskPolicy.initialFeatures(try pack(["timingPort":10])) == [],"missing feature")
let reply=try NativeCornerMaskPolicy.enable(in:pack(["eventPort":123,"timingPort":456,"enabledFeatures":["hevc","viewAreas"]]))
check(NSDictionary(dictionary:["eventPort":123,"timingPort":456,"enabledFeatures":["hevc","viewAreas","cornerMasks"]]).isEqual(to:try unpack(reply)),"only append known feature")
check(NSDictionary(dictionary:try unpack(reply)).isEqual(to:try unpack(NativeCornerMaskPolicy.enable(in:reply))),"idempotence")
print("PASS: actual Swift native-corner plist policy, full-canvas declaration, 7 geometry refusals, offer separation, reply and idempotence")
'''
with tempfile.TemporaryDirectory() as d:
    t=Path(d); (t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)
