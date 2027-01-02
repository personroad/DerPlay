#!/usr/bin/env python3
"""Actual extracted geometry and touch state; no UIKit/physical-dash claims."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
def part(s,a,b):
 i=s.index(a);return s[i:s.index(b,i)]
ui=(r/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
geo=part(ui,'    private struct MotionGeometry {','    private var motionGeometry:').replace('private struct','struct',1)
transport=(r/'App/Protocols/EasyConn/EasyConnDiscoveryTransport.swift').read_text()
touch=part(transport,'struct EasyConnNormalizedTouch:','#if canImport(Network)')
core=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
canvas=part((core/'Video/VideoTypes.swift').read_text(),'public struct VideoCanvas:','\n}',)+'\n}\n'
dash=part((core/'Link/LinkTypes.swift').read_text(),'public struct DashTouch:','\n}')+'\n}\n'
fixture='import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'+geo+canvas+dash+touch+'''
let sizes: [(CGFloat, CGFloat)] = [(320,568),(393,852),(852,393),(1024,1366),(1366,1024)]
for (w,h) in sizes {
 let width = min(w - 32, CGFloat(376))
 let row = CGRect(x: (w - width) / 2, y: h - 200, width: width, height: 168)
 let start=CGRect(x:row.midX-75,y:row.maxY-70,width:150,height:56)
 let g=MotionGeometry(bounds:CGRect(x:0,y:0,width:w,height:h),height:row.minY-12,home:start,card:row,menuBottom:row.midY-8)
 precondition(g.cardFrame(at:0)==row)
 for i in 0...100 {let p=CGFloat(i)/100;let c=g.cardFrame(at:p),m=g.menuFrame(at:p)
  precondition(c.minX == row.minX && c.width == row.width)
  precondition(abs(c.maxY - row.maxY) < 0.00001)
  precondition(abs(m.maxY - g.menuBottom) < 0.00001)
  precondition(abs(m.minY - c.minY) < 0.00001)
  precondition(abs(m.height - (g.menuBottom - c.minY)) < 0.00001)
  precondition(g.home == start && m.maxY <= start.minY)
 }
}
print("PASS: 505 model geometry states; fixed bottom/progress/primary slot")
// Build283: compare real outer gaps, including safe-area fallback and compact cases.
var gapCases = 0
for (w,h) in sizes {
 for safe in [CGFloat(0), 24, 59] {
  for gap in [CGFloat(10), 48, 82, 100] {
   let bounds = CGRect(x: 0,y: 0,width: w,height: h)
   let row = CGRect(x: 16,y: h-gap-120,width: w-32,height: 120)
   let top = MotionGeometry.expandedTop(bounds:bounds,card:row,safeTop:safe)
   let desired = max(gap,safe+8)
   precondition(top == min(row.minY,desired))
   if desired <= row.minY && gap >= safe+8 { precondition(top == gap) }
   let g = MotionGeometry(bounds:bounds,height:row.minY-top,home:row,card:row,menuBottom:row.midY)
   for i in 0...100 {
    let c = g.cardFrame(at:CGFloat(i)/100)
    precondition(abs(c.maxY-row.maxY)<0.00001 && c.minY>=top-0.00001)
   }
   if g.height > 0 {
    for j in -10...110 {
     let p = g.dragProgress(from:1,translation:g.height * CGFloat(j)/100)
     let c = g.cardFrame(at:p), m = g.menuFrame(at:p)
     precondition(p >= 0 && p <= 1 && abs(c.maxY-row.maxY)<0.00001)
     precondition(abs(m.minY-c.minY)<0.00001 && abs(m.maxY-g.menuBottom)<0.00001)
     precondition(g.releaseOpen(progress:p,velocity:0,cancelled:true,returnOpen:true))
     precondition(!g.releaseOpen(progress:p,velocity:0,cancelled:true,returnOpen:false))
     precondition(g.releaseOpen(progress:p,velocity:0,cancelled:false,returnOpen:true) == (p > 0.5))
    }
    precondition(g.releaseOpen(progress:0.8,velocity:g.height*3,cancelled:false,returnOpen:true)==false)
   }
   gapCases += 1
  }
 }
}
let tight = MotionGeometry.expandedTop(bounds:CGRect(x:0,y:0,width:320,height:200),card:CGRect(x:16,y:45,width:288,height:140),safeTop:59)
precondition(tight == 45)
let shifted = MotionGeometry.expandedTop(bounds:CGRect(x:0,y:20,width:393,height:852),card:CGRect(x:16,y:650,width:361,height:140),safeTop:59)
precondition(shifted == 102)
print("PASS: 60 actual symmetric/safe-area geometry cases, 6060 interpolation states, compact refusal and shifted bounds")
for (w,h) in [(1080,2340),(1280,720),(2016,752),(720,1280),(800,480)] {
 let c=VideoCanvas(width:w,height:h,requestedWidth:1080,requestedHeight:2340)
 var t=EasyConnTouchState()
 func d(_ a:DashTouch.Action,_ x:Int,_ y:Int,_ id:Int=0)->DashTouch{.init(action:a,pointerId:id,x:x,y:y)}
 precondition(t.update(d(.down,w/2,64965),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.move,w/2,h/2),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.up,0,0),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.down,w/2,h/2),canvas:c,strictBounds:true)?.count==1)
 precondition(t.update(d(.down,0,0,1),canvas:c,strictBounds:true)?.count==2)
 precondition(t.update(d(.move,w,h/2),canvas:c,strictBounds:true)?.map{$0.id}==[1])
 precondition(t.update(d(.move,w/2,h/2),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.up,65535,65535,1),canvas:c,strictBounds:true)==[])
 precondition(t.update(d(.down,w-1,h-1),canvas:c,strictBounds:true)?.first?.y==1)
 t.reset();precondition(t.count==0 && t.update(d(.move,0,0),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.down,w/2,64965),canvas:c)?.first?.y==1) // legacy untouched
}
precondition(Int(Int16(bitPattern:64965)) == -571)
print("PASS: five actual logged rasters, invalid down/move/up, multitouch, reset, dedicated historical mapping")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
assert 'button.frame = geometry.home' in ui and 'panel.frame = geometry.menuFrame(at: progress)' in ui
assert 'panelMaterial' not in ui[ui.index('final class ConnectionControlLayer:'):]
controller=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
bridge=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
assert 'guard let canvas = rawGenericCanvas ? acknowledgedCanvas : canvas' in bridge
assert 'options.clampTouchesToCanvas = false' in bridge
assert 'if let profile = outputMode.motorcycleProfile, !genericEasyConn' in controller
assert 'let autoMatch = followsCarScreen && legacyGenericEasyConnRaster == nil' in controller
assert 'self.sharedRasterSettingChanged()' in controller
assert 'func retireLegacyGenericEasyConnRaster()' in controller
assert 'openHomeSettings(connectionOnly: false)' in controller
assert 'switchSettingsRoot(connectionOnly: connectionOnly, navigation: navigation)' in controller

# The same geometry animator owns frame and drag progress; no separate favourite sheet.
card = part(ui, 'final class DerPlayHomeControlCard:', '@MainActor final class DerPlayHomeConnectionProgressView:')
layer = part(ui, 'final class ConnectionControlLayer:', 'final class DerPlayPreviewMark:')
transition = part(layer, 'private func makeTransition(', 'func setExpanded(')
assert 'self.render(destination)' in transition and 'self.homeCard?.setSettingsExpanded(destination == 1)' in transition
assert 'UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.88)' in transition
assert 'let regular = settingsExpanded' in card
assert 'material.overrideUserInterfaceStyle = .dark' in card
assert 'regularGlassPreferenceKey' not in ui
assert 'readabilityBackdrop' not in ui and 'glassMenuBackdropTint' not in ui
assert 'glass.tintColor' not in card and 'clearGlassTint' not in ui and 'backdropTint' not in layer
assert 'panel.alpha = progress' not in layer and 'panel.alpha = 1' in layer
assert 'homeCard.setSurfaceFrame(convert(frame, to: parent))' in layer
assert 'material.frame = bounds' in card and 'material.autoresizingMask = []' in card
assert 'freezeMenuContent(geometry)' in layer and 'motionContentHeight?.isActive = true' in layer
assert 'contentBottom?.isActive = false' in layer and 'thawMenuContent(open: true)' in layer
assert 'panel.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance' in layer
assert 'if nativeRegular != regular' in card and 'UIVisualEffectView(effect: nil)' in card
assert 'material.alpha' not in card and 'layer.cornerRadius = 34' not in card
assert 'animator.pauseAnimation()' not in layer and 'animator.fractionComplete' not in layer
assert 'UIView.performWithoutAnimation { render(next) }' in layer
assert 'geometry.dragProgress(from: dragStart' in layer and 'releaseOpen(progress: progress' in layer
assert 'if dragging || animator != nil { queuedOpen = open; return }' in layer
assert 'if let requested, requested != open { setExpanded(requested); return }' in layer
assert 'targetOpen && progress == 1 && animator == nil' in layer
assert 'animator.stopAnimation(true)' not in layer and 'MotionGeometry.expandedTop(bounds: bounds' in layer
open_profiles=part(controller,'private func openConnectionProfiles()', 'private func connectionProfilesPage()')
prepare=part(controller,'private func prepareConnectionLayer(', 'private func closeConnectionLayer()')
finish=part(controller,'private func finishConnectionLayer()', 'fileprivate func settingsDismissed()')
assert 'prepareConnectionLayer(profiles: true)' in open_profiles and 'setExpanded(true)' in open_profiles
assert 'present(' not in open_profiles and 'makeSettingsSheet' not in open_profiles
assert 'profiles ? connectionProfilesPage() : (connectionOnly ? connectionEditorPage() : rootSettingsPage(connectionOnly: false))' in prepare
assert 'embedConnectionSettings(root: root' in prepare and 'if profiles { profileNavigation = navigation }' in prepare
assert 'profileNavigation = nil' in finish and 'detachConnectionSettings' in finish
assert 'settingsDismissed()' in finish and 'connectionEditor = nil' in finish
assert 'private func openConnectionLayer() { openConnectionProfiles() }' in controller
assert 'navigation.pushViewController(connectionEditorPage(), animated: true)' in controller
assert 'profileNavigation !== navigation && settingsLayerConnectionOnly == connectionOnly' in controller
print('PASS: three shared roots, one geometry spring, direct drag, Clear/night Regular, fallback, profile teardown (source checks; not UIKit execution)')
# Retire the failed flat contrast model; it cannot establish UIKit optics.
settings = (r/'App/DerPlay/UI/SettingsUI.swift').read_text()
assert 'usesEmbeddedSettings == true' in settings and 'choice.setSecondaryInk(menuSecondaryInk)' in settings
assert 'content.secondaryTextProperties.color = .tertiaryLabel' in settings
assert 'SharedGlassSwitchAccessory(toggle)' in settings
assert 'let size = control.intrinsicContentSize' in settings and 'clipsToBounds = false' in settings
assert 'addSubview(control)' in settings and 'control.frame = CGRect(x: 6, y: 4' in settings
assert 'static var embeddedMenuAppearance: UIUserInterfaceStyle { .dark }' in ui
shell = (r/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
assert 'navigation.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance' in shell
assert 'Startup observation: no source/preview after 10s' in controller
assert 'Artwork backdrop render mainMs=' in ui
assert 'Glass menu motion begin targetOpen=' in ui and 'Glass menu motion settled open=' in ui
print('PASS: no backing, native untinted styles, direct drag and geometric reveal, native switch padding, shared appearance and bounded diagnostic source checks; actual UIKit pending')

# Post-289: one parent-level edge gesture, with page/depth/generation captured
# before movement. Native modal navigation remains unchanged. This is source
# wiring plus an extracted pure Swift policy, not UIKit touch delivery.
nav=part(ui,'final class DerPlayGlassNavigationController:', 'final class DerPlayMenuExteriorControl:')
back=part(nav,'func requestBackOrClose()', 'private func configureMenuBackGestures()')
assert 'guard usesEmbeddedSettings, acceptsMenuBack, let page = topViewController' in back
assert 'if depth > 1' in back and 'return popViewController(animated: true) != nil' in back and 'guard depth == 1, let onClose' in back
assert 'view.endEditing(true)' in back and 'topViewController === page' in back and 'sameOrigin' in back
assert 'interactivePopGestureRecognizer?.isEnabled = !usesEmbeddedSettings && viewControllers.count > 1' in nav
assert 'interactiveContentPopGestureRecognizer?.isEnabled = false' in nav
assert 'guard !usesEmbeddedSettings, acceptsMenuBack' in nav
assert 'menuNavigationGeneration &+= 1' in nav and 'func makeEdgeBackAction()' in nav
assert 'self.topViewController === page' in nav and 'currentDepth: self.viewControllers.count' in nav
assert all(x not in ui for x in ('leftwardBackEdge','headerBackSwipe','rootBackEdge','exteriorBackEdge'))
assert 'addGestureRecognizer(menuBackEdge)' in layer and 'backdropTap.require(toFail: menuBackEdge)' in layer
assert 'backdrop.addTarget' not in layer
handler=part(layer,'private func handleMenuBackEdge(', 'func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive')
assert handler.index('edgeBackAction = nil') < handler.index('_ = action?()')
assert 'case .cancelled, .failed:' in handler and 'DerPlayMenuBackPolicy.completes' in handler
assert 'edgeBackAction = onEdgeBackAction?()' in layer and 'DerPlayMenuBackPolicy.startsAtEdge' in layer
assert 'DerPlayMenuBackPolicy.begins' in layer and 'shouldBeRequiredToFailBy' in layer
assert 'transitionCoordinator == nil, presentedViewController == nil' in nav
assert 'topViewController?.presentedViewController == nil' in nav
assert 'targetOpen && progress == 1 && acceptsPlaybackTap && canDrag?() != false' in layer
assert 'backdrop.frame = geometry.bounds' in layer
assert 'backdrop.excludedCardFrame = frame.offsetBy(dx: -geometry.bounds.minX, dy: -geometry.bounds.minY)' in layer
assert '!excludedCardFrame.contains(point)' in ui
assert 'backdrop.isHidden = !open' in layer
assert 'onExteriorCloseRequest?()' in part(layer,'private func closeFromBackdrop(', 'private func handleMenuBackEdge(')
assert 'onBackRequest' not in part(layer,'private func closeFromBackdrop(', 'private func handleMenuBackEdge(')
assert 'layer.onExteriorCloseRequest = onClose' in shell and 'layer?.onExteriorCloseRequest = nil' in shell
assert 'return onBackRequest?() ?? false' in part(layer,'override func accessibilityPerformEscape()', 'private func updatePlaybackBacking()')
assert 'navigation.onClose = onClose' in shell
assert 'navigation.canRequestBack = { [weak layer] in layer?.acceptsMenuBack == true }' in shell
assert 'layer.onBackRequest = { [weak navigation] in navigation?.requestBackOrClose() ?? false }' in shell
assert 'layer.onEdgeBackAction = { [weak navigation] in navigation?.makeEdgeBackAction() }' in shell
assert 'layer?.onBackRequest = nil' in shell and 'layer?.onEdgeBackAction = nil' in shell
policy=part(ui,'enum DerPlayMenuBackPolicy {','/// Transparent hit target')
with tempfile.TemporaryDirectory() as tmp:
    source=Path(tmp)/'main.swift'; exe=Path(tmp)/'edge'
    source.write_text('import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'+policy+r'''
var cases = 0
for width: CGFloat in [320, 393, 852, 1024, 1366] {
    let bounds = CGRect(x: 0, y: 0, width: width, height: 800)
    let cardWidth = min(376, width - 32)
    let card = CGRect(x: (width - cardWidth)/2, y: 80, width: cardWidth, height: 640)
    for x in stride(from: CGFloat(-1), through: width + 1, by: 1) {
        let expected = x >= 0 && x <= width / 2
        precondition(DerPlayMenuBackPolicy.startsAtEdge(x, bounds: bounds, card: card) == expected)
        cases += 1
    }
}
// Fractional midpoint, nonzero origin, rotation, invalid geometry.
for width: CGFloat in [320, 393, 430, 852, 1024, 1366] {
    for origin: CGFloat in [-25, 0, 17] {
        let bounds = CGRect(x: origin, y: 20, width: width, height: 400)
        let card = CGRect(x: bounds.midX - 100, y: 40, width: 200, height: 320)
        for delta: CGFloat in [-0.01, 0, 0.01] {
            precondition(DerPlayMenuBackPolicy.startsAtEdge(bounds.midX + delta, bounds: bounds, card: card) == (delta <= 0))
            precondition(DerPlayMenuBackPolicy.startsAtEdge(bounds.minX + delta, bounds: bounds, card: card) == (delta >= 0))
            cases += 2
        }
        precondition(!DerPlayMenuBackPolicy.startsAtEdge(.nan, bounds: bounds, card: card))
        precondition(!DerPlayMenuBackPolicy.startsAtEdge(bounds.midX, bounds: .zero, card: card))
        precondition(!DerPlayMenuBackPolicy.startsAtEdge(bounds.midX, bounds: bounds, card: .zero))
        cases += 3
    }
}
for depth in 0...5 { for currentDepth in 0...5 { for generation in 0...4 { for currentGeneration in 0...4 {
    precondition(DerPlayMenuBackPolicy.sameOrigin(depth: depth, generation: generation, currentDepth: currentDepth, currentGeneration: currentGeneration) == (depth > 0 && depth == currentDepth && generation == currentGeneration))
    cases += 1
}}}}
let p = DerPlayMenuBackPolicy.self
precondition(p.begins(velocity: CGPoint(x: 100, y: 0)))
precondition(!p.begins(velocity: CGPoint(x: -100, y: 0)))
precondition(!p.begins(velocity: CGPoint(x: 30, y: 80)))
precondition(p.completes(translation: CGPoint(x: 44, y: 2), velocity: .zero))
precondition(p.completes(translation: CGPoint(x: 18, y: 2), velocity: CGPoint(x: 350, y: 0)))
precondition(!p.completes(translation: CGPoint(x: 17, y: 0), velocity: CGPoint(x: 1000, y: 0)))
precondition(!p.completes(translation: CGPoint(x: 43, y: 0), velocity: .zero))
precondition(!p.completes(translation: CGPoint(x: 44, y: 50), velocity: CGPoint(x: 500, y: 0)))
precondition(!p.completes(translation: CGPoint(x: -50, y: 0), velocity: .zero))
precondition(!p.completes(translation: CGPoint(x: 20, y: 0), velocity: CGPoint(x: 350, y: 500)))
print("PASS: actual Swift edge policy \(cases + 10) range/origin/direction/completion cases")
''')
    subprocess.run(['swiftc','-swift-version','5',str(source),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
print('PASS: single embedded edge owner, origin lock, distinct exterior tap, modal/animation guards and bottom control passthrough (source checks only)')
