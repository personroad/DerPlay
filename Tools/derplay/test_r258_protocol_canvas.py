"""R258 candidate: test actual Swift geometry and static protocol wiring."""
import pathlib, subprocess, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parents[2]
class ProtocolCanvasTests(unittest.TestCase):
    def test_measured_geometry(self):
        source = (ROOT/'App/ReceiverViewController.swift').read_text()
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)
            protocol = (ROOT/'App/CarPlayInfo.swift').read_text()
            (p/'Geometry.swift').write_text('import Foundation\n'+source[source.index('struct LocalPhoneGeometryEvidence: Codable, Equatable {'):]+ '\n' +protocol[protocol.index('struct LocalProtocolSafeArea: Equatable {'):])
            (p/'main.swift').write_text('''import Foundation
let sig = LocalPhoneGeometryEvidence.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874, nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "test")
var e = LocalPhoneGeometryEvidence(signature: sig, width: 780, height: 402, containerWidth: 874, containerHeight: 402)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == nil)
e.measuredInsets = .init(top: 0, left: 47, bottom: 21, right: 0)
let a = e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804)!
precondition(a == LocalProtocolSafeArea(x:94,y:0,width:1560,height:804))
precondition(a.fields["drawUIOutsideSafeArea"] as? Bool == true)
precondition(a.fields["originXPixels"] as? Int == 94)
e.measuredInsets = .init(top: 0, left: 0, bottom: 21, right: 47)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == a)
e.measuredInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == LocalProtocolSafeArea(x:0,y:0,width:1748,height:804))
precondition(e.protocolSafeArea(for: sig, rasterWidth: 804, rasterHeight: 1748) == nil)
e.measuredInsets = .init(top: 0, left: .nan, bottom: 0, right: 0)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == nil)
e.measuredInsets = .init(top: 0, left: 500, bottom: 0, right: 0)
precondition(e.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == nil)
precondition(!LocalProtocolSafeArea(x:1,y:0,width:1748,height:804).isValid(canvasWidth:1748,canvasHeight:804))
var first = LocalPhoneGeometryEvidence(signature: sig, width: 780, height: 402, containerWidth: 874, containerHeight: 402)
first.measuredInsets = .init(top: 3, left: 47, bottom: 21, right: 0)
var second = first
second.measuredInsets = .init(top: 0, left: 0, bottom: 10, right: 52)
// R442: a later valid sample may shrink top and side insets; no historical union.
precondition(second.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == LocalProtocolSafeArea(x:104,y:0,width:1540,height:804))
precondition(first.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == LocalProtocolSafeArea(x:94,y:6,width:1560,height:798))
var smaller = second
smaller.measuredInsets = .init(top: 0, left: 0, bottom: 10, right: 40)
precondition(smaller.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == LocalProtocolSafeArea(x:80,y:0,width:1588,height:804))
var invalid = first
invalid.measuredInsets = .init(top: 0, left: .nan, bottom: 0, right: 0)
precondition(invalid.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == nil)
let other = LocalPhoneGeometryEvidence.ScreenSignature(logicalShortSide: 402, logicalLongSide: 874, nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "other")
var stale = LocalPhoneGeometryEvidence(signature: other, width: 780, height: 402, containerWidth: 874, containerHeight: 402)
stale.measuredInsets = first.measuredInsets
precondition(stale.protocolSafeArea(for: sig, rasterWidth: 1748, rasterHeight: 804) == nil)
print("R258 protocol geometry PASS")
''')
            subprocess.run(['swiftc',str(p/'Geometry.swift'),str(p/'main.swift'),'-o',str(p/'smoke')],check=True)
            subprocess.run([str(p/'smoke')],check=True)
    def test_protocol_canvas_and_safe_area_are_separate(self):
        s=(ROOT/'App/CarPlayInfo.swift').read_text()
        self.assertIn('var view = area; var safe = area',s)
        self.assertIn('safe = local.fields',s)
        self.assertIn('view["safeArea"] = safe',s)
        self.assertIn('touchDescriptor(width: config.width, height: config.height)',s)
    def test_local_scope_and_fallback(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('if usesLocalPhoneAutoGeometry, plan.localSafeAreaUsed',s)
        self.assertIn('localFullCanvasActive = CarPlayGeometryWire.permitsLocalFullCanvas(measured: measured,',s)
        self.assertIn('let measured = config.localProtocolSafeArea.map',s)
        self.assertIn('let decision = CarPlayGeometryWire.decide(config.officialGeometrySnapshot,',s)
        self.assertIn('decision: decision, dynamic: dynamic)',s)
        self.assertIn('guard usesLocalPhoneAutoGeometry else { return .zero }',s)
        self.assertIn('localFullCanvasActive = false',s)
    def test_bms_uses_uikit_safe_area(self):
        s=(ROOT/'App/BMSOverlay.swift').read_text()
        for edge in ('top','bottom','leading','trailing','width'):
            self.assertIn('surface.safeAreaLayoutGuide.'+edge+'Anchor',s)
