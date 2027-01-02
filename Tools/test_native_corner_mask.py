#!/usr/bin/env python3
"""Build252: replace retired experiment gate with exact baseline/actual plist regression.
No Git history required in CI. Explicit protocol changes must update this pinned baseline
with evidence, not silently revive the retired experiment. No device pixel claim.
"""
from pathlib import Path
import hashlib, subprocess, tempfile, shutil
r=Path(__file__).resolve().parents[1]
# Recorded from pre-experiment Git 5da1165.
expected = {'App/DerPlay/Adapters/ReceiverAppHost.swift': '6aa25a86c625a143314951edd9312d03b9f055b2965834988a1a97cee959727f', 'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift': '01176e817a5a345b85bd3d75fd97ff8ab5922aa412663fc2bb442765b17d0c13', 'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift': '0fec54b7add3167c78f5277d8d3f3423ed0b13556c25bed771d0abc25dce28f7', 'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift': '96a46b34683f3b457e2813183cf378dbb56bfdc761452211abf6c38f02c1791f', 'App/Protocols/CarPlay/Session/CarPlayControlSession.swift': 'a0e29e65a393f25132431e2c8050c508ea16517695f95c6623a1c0afa8a135dd', 'App/Protocols/CarPlay/Session/CarPlayReceiverEngine.swift': '78dbdf7bba40e11a9c0717fee6f6c2101cca4b24f51ecde4f2ca438726883659'}
# Exact reviewed current bytes, in addition to the original historical baseline.
# Build255 diagnostic-only change; Build259 UI preset retirement; Build275
# 381e8cfd42eb4452ec53b43ceffcb2af17dd70ed generic native FPS override fix.
# No Git history required in CI; do not compute these pins from the working tree.
approved = {
    'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift': 'cb1956a7033df82f221c073a0283cbc2c68c1c5be2592b046d5b20069224f786',
    'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift': 'e47ffe78db2bb3485e6ea8c0828f196037c8d2ef66efb748e65dca29128fa3ad',
    'App/Protocols/CarPlay/Session/CarPlayControlSession.swift': 'f5e75aef02e03c24538438ca6bc7054530f0658712ec4fe8784b7a60812ec13f',
    'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift': '35431fc7175f22dbbaefd94d6ddf4cd4665f84ef75a471c17cc484f349f97944',
}
old_fps = '        result.rawFPS = ProjectionConfigurationPolicy.supportsRawFPS(request.fps) ? request.fps : nil\n'
b275_fps = """        // Standard generic preflight must not bypass the selected native maximum via
        // CarPlayInfoBuilder's rawFPS override. Keep exact selected reports (including 24/25/53).
        // Other profiles retain their established policy; the original peer report is unchanged.
        if motorcycleProfile == .easyConnGeneric && request.fps != result.maxFPS {
            result.rawFPS = nil
        } else {
            result.rawFPS = ProjectionConfigurationPolicy.supportsRawFPS(request.fps) ? request.fps : nil
        }
"""

OEM_MASK_REVERSE = {'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift': [(b'        var oemIconPrerendered = true\n', b''), (b'"prerendered": config.oemIconPrerendered', b'"prerendered": true')], 'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift': [(b',\n            oemIconPrerendered: config.oemIconPrerendered', b'')], 'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift': [(b'    var oemIconPrerendered = true\n', b'')]}

def verify_pinned_source(path, data):
    # First pin every current byte, including the explicitly authorized OEM mask flag.
    assert hashlib.sha256(data).hexdigest() == approved.get(path, expected[path]), path
    # Pending Build294: /info-to-successful-SETUP evidence only. Preserve the
    # pre-existing wire generator and control behavior via exact reverse checks.
    if path.endswith('/CarPlayInfo.swift'):
        start=data.index(b'/// Diagnostic snapshot of the actual /info plist')
        end=data.index(b'enum CarPlayInfo {',start)
        assert hashlib.sha256(data[start:end]).hexdigest()=='ddb28f1fbee821e323e2a7d7ad66f8a22d006552932324c079ab3cad3508d466'
        data=data[:start]+data[end:]
        assert hashlib.sha256(data).hexdigest()=='5d936a6ae7793ec61defe8fba7c0dcae6af596ea6a4c2e41b15d6bb447f0aca6'
    if path.endswith('/CarPlayControlSession.swift'):
        replacements = [
            (b'\nextension CarPlayMediaSession: ReceiverScopedAudioMediaSession {}\n', b''),
            (b'    private var setupDeclarationEvidence: CarPlaySetupDeclarationEvidence?\n', b''),
            (b'                self.media!.setupDeclarationEvidence = setupDeclarationEvidence\n'
             b'                let reply = try self.media!.setup(request.body)\n'
             b'                for evidence in CarPlaySetupDeclarationEvidence.acceptedStreams(request.body, declaration: setupDeclarationEvidence) {\n'
             b'                    log("CarPlay SETUP declaration comparison: " + evidence)\n'
             b'                }\n'
             b'                return RTSPResponse(body: reply, contentType: "application/x-apple-binary-plist")',
             b'                return RTSPResponse(body: try self.media!.setup(request.body), contentType: "application/x-apple-binary-plist")'),
            (b'            setupDeclarationEvidence = CarPlaySetupDeclarationEvidence(body: body, authenticated: control.isEncrypted && authenticated)\n', b''),
        ]
        for before, after in replacements:
            assert data.count(before)==1
            data=data.replace(before,after,1)
    # Reverse only the three authorized OEM-mask edits before historical comparison.
    for before, after in OEM_MASK_REVERSE.get(path, []):
        assert data.count(before) == 1, path
        data = data.replace(before, after, 1)
    if path.endswith('/CarPlayInfo.swift'):
        # Build255 adds diagnostic-only physical size evidence. Undo ONLY
        # the three specific lines and their two interpolation references.
        text=data.decode()
        begin=text.index('        let physicalWidth = display["widthPhysical"] as? Int')
        end=text.index('        let initial = display["initialViewArea"]',begin)
        assert text[begin:end].count('\n') == 3
        assert text.count(r'\(physical)') == 2
        data=(text[:begin]+text[end:]).replace(r'\(physical)','').encode()
    if path.endswith('/ReceiverConfiguration.swift'):
        # Reverse only the exact reviewed Build275 hunk and Build259 retirement.
        text=data.decode()
        assert text.count(b275_fps)==1, path
        text=text.replace(b275_fps,old_fps,1)
        anchor='\n    // Compatibility names keep existing UI and persisted choice indices stable.'
        retired='    /// Choices for "CarPlay 图标大小", as declared screen widths (OpenXPlay offers the same four).\n    static let iconSizes: [(title: String, widthMM: Int)] = [(CWL("大"), 125), (CWL("默认"), 200), (CWL("较小"), 250), (CWL("最小"), 300)]\n'
        assert text.count(anchor)==1 and 'static let iconSizes:' not in text
        data=text.replace(anchor,retired+anchor,1).encode()
    assert hashlib.sha256(data).hexdigest()==expected[path], path

for path in expected:
    verify_pinned_source(path,(r/path).read_bytes())
print('PASS: 6 current source pins and exact historical baseline after reversing reviewed Build255/259/275 OEM-mask and pending SETUP evidence differences')

# Negative fixtures must not mutate repository files or accept historical bytes
# in place of the current approved fix. Exercise both the protected source and
# the explicitly reviewed sections (including the previously normalized diagnostics).
def must_reject(path, data):
    try:
        verify_pinned_source(path,data)
    except AssertionError:
        return
    raise AssertionError('unexpectedly accepted source mutation: '+path)

negative=0
for path in expected:
    data=(r/path).read_bytes()
    must_reject(path,data+b'\n// unreviewed change\n'); negative+=1
    if path.endswith('/ReceiverConfiguration.swift'):
        for mutated in (data.replace(b275_fps.encode(),old_fps.encode(),1),
                        data.replace(b'request.fps != result.maxFPS',b'request.fps == result.maxFPS',1),
                        data.replace(b'Other profiles retain',b'Other profiles change',1)):
            assert mutated!=data
            must_reject(path,mutated); negative+=1
    if path.endswith('/CarPlayInfo.swift'):
        mutated=data.replace(b'let physicalWidth =',b'let physicalWidth  =',1)
        assert mutated!=data
        must_reject(path,mutated); negative+=1
print(f'PASS: {negative} unauthorized source mutations rejected, including Build275 rollback and diagnostic-only bytes')
vc=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
for removed in ('nativeCornerPreferenceSection','nativeRectangularOutputRequested','prefersNativeRoundedOutput','derplay.nativeCarPlayCornerIntent'):
    assert removed not in vc, removed
print('PASS: no active setting or saved preference read')
if not shutil.which('swiftc'):
    raise SystemExit('swiftc required for restored native protocol test')
fixture=r'''import Foundation
var n=0
for (w,h) in [(1280,720),(2210,1080),(800,480),(720,1280)] {
 for inset in [0,20] {
  for draw in [true,false] {
   for secondary in [true,false] {
    let area:[String:Any] = ["originXPixels":0,"originYPixels":0,"widthPixels":w,"heightPixels":h]
    let safe:[String:Any] = ["originXPixels":inset,"originYPixels":inset,"widthPixels":w-2*inset,"heightPixels":h-2*inset,"drawUIOutsideSafeArea":draw]
    var view=area; view["safeArea"]=safe; view["viewAreaStatusBarEdge"]=2
    let info=CarPlayInfo.build(.init(width:w,height:h,widthPhysicalMM:160,maxFPS:60,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:true,oemIconPNG:nil,oemIconLabel:"fixture",view:view,externalMapEnabled:secondary))
    let encoded=try PropertyListSerialization.data(fromPropertyList:info,format:.binary,options:0)
    let decoded=try PropertyListSerialization.propertyList(from:encoded,format:nil) as! [String:Any]
    let displays=decoded["displays"] as! [[String:Any]]
    precondition(displays.count == (secondary ? 2 : 1))
    for d in displays {
      precondition(d["cornerMasks"] == nil)
      let views=d["viewAreas"] as! [[String:Any]]
      precondition(views.count==1)
      let actual=views[0]
      let actualSafe=actual["safeArea"] as! [String:Any]
      for key in ["originXPixels","originYPixels","widthPixels","heightPixels"] {
       precondition(actual[key] as? Int == area[key] as? Int)
       precondition(actualSafe[key] as? Int == safe[key] as? Int)
      }
      precondition(actualSafe["drawUIOutsideSafeArea"] as? Bool == draw)
      precondition(actual["viewAreaStatusBarEdge"] as? Int == 2)
      precondition(d["widthPixels"] as? Int == w && d["heightPixels"] as? Int == h)
    }
    n += 1
   }
  }
 }
}
print("PASS: actual Swift /info serialization \(n) combinations, full/inset Safe Area, drawOutside, portrait, secondary display")
var physicalCases=0
for (w,h) in [(800,480),(1280,720),(1920,1080),(2210,1080),(830,1108),(1082,1234)] {
 for mm in [50,125,200,250,300,325,1000] {
  let view:[String:Any] = ["widthPixels":w,"heightPixels":h]
  let info=CarPlayInfo.build(.init(width:w,height:h,widthPhysicalMM:mm,maxFPS:60,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:false,oemIconPNG:nil,oemIconLabel:"fixture",view:view))
  let body=try PropertyListSerialization.data(fromPropertyList:info,format:.binary,options:0)
  let decoded=try PropertyListSerialization.propertyList(from:body,format:nil) as! [String:Any]
  let display=(decoded["displays"] as! [[String:Any]])[0]
  let height=max(1,Int((Double(mm)*Double(h)/Double(w)).rounded()))
  precondition(display["widthPhysical"] as? Int == mm && display["heightPhysical"] as? Int == height)
  precondition(display["widthPixels"] as? Int == w && display["heightPixels"] as? Int == h)
  precondition(CarPlayInfo.declarationEvidence(body).contains("physicalMM=\(mm)x\(height)"))
  physicalCases += 1
 }
}
print("PASS: actual Swift physical size /info + diagnostic \(physicalCases) cases; no peer response asserted")
'''
with tempfile.TemporaryDirectory() as d:
    t=Path(d); (t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)
