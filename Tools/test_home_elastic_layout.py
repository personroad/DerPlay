#!/usr/bin/env python3
"""Compile production home layout arithmetic on host Swift; not UIKit rendering."""
from pathlib import Path
import subprocess, tempfile, shutil
root=Path(__file__).resolve().parents[1]
shell=(root/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
vc=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
model=shell.split('struct DerPlayHomeElasticLayout: Equatable {',1)[1].split('// Hosts the unchanged R518 views.',1)[0]
assert 'homePreviewSourceAspect' in vc and 'appliedHomeElasticLayout != next' in vc
assert 'scroll.leadingAnchor.constraint(equalTo: homeSafeAreaGuide.leadingAnchor)' in vc
assert 'titleLabel.heightAnchor.constraint(equalToConstant: 40)' in vc
assert 'UIAccessibility.isReduceMotionEnabled' in vc
assert 'setDashboardLayoutHeight(presentation.information)' in vc
assert 'maximumInformationRows: derPlayShell.dashboardMaximumRows' in vc
assert 'UIViewPropertyAnimator(duration: 0.38' in shell
assert 'connectionControlLayer?.reconcileHomeLayoutAnimation()' in vc
glass=(root/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
follow=glass.split('func reconcileHomeLayoutAnimation()',1)[1].split('// Reconcile the final',1)[0]
assert 'render(progress)' in follow and 'performWithoutAnimation' not in follow
swift=r'''
let screens: [(CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat)] = [
 // width, height, safe top, bottom, left, right. Representative sizes, not device measurements.
 (320,568,20,0,0,0),(375,667,20,0,0,0),(375,812,44,34,0,0),
 (390,844,47,34,0,0),(393,852,59,34,0,0),(402,874,62,34,0,0),
 (430,932,59,34,0,0),(440,956,62,34,0,0),(768,1024,24,20,0,0),
 (820,1180,24,20,0,0),(1024,1366,24,20,0,0),(844,390,0,21,47,47),
 (932,430,0,21,59,59),(667,375,0,0,0,0),(568,320,0,0,0,0),
 (1366,1024,24,20,0,0),(500,260,0,20,0,0),(320,240,0,0,0,0)]
let ratios: [CGFloat] = [0.25,720/1280,1178/2556,0.75,1,1108/830,1280/720,2.17,3]
var count=0
for (width,height,top,bottom,left,right) in screens {
 let safeW=width-left-right, safeH=height-top-bottom, w=min(720,safeW-32)
 let card: CGFloat=safeH<300 ? 144 : 168
 for a in ratios { for rowHeight in [CGFloat(28),32,44,60,96] { for limit in [0,1,4] { for actions in [0,1,2] { for vehicle in [CGFloat(0),64,160] {
   let p=DerPlayHomeElasticLayout.resolve(aspect:a,columnWidth:w,safeWidth:safeW,safeHeight:safeH,cardHeight:card,informationRowHeight:rowHeight,maximumInformationRows:limit,informationActions:actions,vehicleHeight:vehicle)
   precondition((20...32).contains(p.titleSize) && p.titleHeight == p.titleSize+8)
   precondition((8...24).contains(p.titleTop) && (12...48).contains(p.cardBottom))
   let minRows = limit > 0 ? 1 : 0
   let fixedInfo = CGFloat(actions) * max(44,rowHeight) + 8
   let minInfo = fixedInfo + CGFloat(minRows) * rowHeight
   precondition((minRows...limit).contains(p.information.rows))
   precondition(p.informationHeight == fixedInfo + CGFloat(p.information.rows)*rowHeight)
   precondition(p.information.actionHeight >= 44 && p.information.actionCount == actions)
   precondition(p.rowWidth>0 && p.rowWidth <= w && !p.rotated && abs(p.rowAspect-a)<1e-9)
   precondition(abs(p.ratio*p.rowAspect-1)<1e-9)
   if safeW <= safeH*1.2 || w<400 || a<=1 { precondition(!p.split) }
   if p.split { precondition(p.rowWidth <= (w-12)/2) }
   let viewport=max(0,safeH-card-p.cardBottom-p.titleTop-p.titleHeight)
   let budget=max(0,viewport-vehicle-(p.split ? 24 : 36+minInfo))
   let cap=p.split ? (w-12)/2 : w
   let fallback=min(cap,p.split ? 80 : 120)
   precondition(abs(p.rowWidth-min(cap,max(fallback,budget/a)))<1e-8)
   // If the viewport can fit the minimum preview, it must not overflow the budget.
   if budget >= fallback*a { precondition(p.rowWidth*a <= budget+1e-8) }
   let preferred = p.split ? min(max(0,viewport-vehicle-24),p.rowWidth*a) : max(0,viewport-vehicle-p.rowWidth*a-108)
   if p.information.rows > minRows { precondition(p.informationHeight <= preferred+1e-8) }
   if p.information.rows < limit { precondition(p.informationHeight+rowHeight > preferred-1e-8) }
   if !p.split && budget >= fallback*a {
      let gap = (viewport-vehicle-p.rowWidth*a-p.informationHeight)/3
      precondition(gap >= 12-1e-8)
      if p.information.rows > minRows { precondition(gap >= 36-1e-8) }
   }
   count += 1
 }}}}}
}
func portrait(_ h:CGFloat,_ a:CGFloat)->DerPlayHomeElasticLayout {
 DerPlayHomeElasticLayout.resolve(aspect:a,columnWidth:361,safeWidth:393,safeHeight:h,cardHeight:168,informationRowHeight:32,maximumInformationRows:4,informationActions:0,vehicleHeight:0)
}
let wide=portrait(759,720/1280)
precondition(wide.titleSize==32 && wide.cardBottom==48 && wide.rowWidth==361 && !wide.split)
let tall=portrait(759,1108/830)
precondition(tall.rowWidth>300 && !tall.split)
let narrow=portrait(759,1280/720)
precondition(narrow.rowWidth>174 && !narrow.split && narrow.titleSize==20 && narrow.information.rows==1 && narrow.informationHeight==40)
// Progressively tighter height cannot enlarge any discretionary chrome or video.
var prior=portrait(1000,1.78)
for h in stride(from:CGFloat(999),through:240,by:-1) {
 let p=portrait(h,1.78)
 precondition(p.titleSize<=prior.titleSize && p.cardBottom<=prior.cardBottom && p.informationHeight<=prior.informationHeight && p.rowWidth<=prior.rowWidth+1e-8)
 prior=p; count += 1
}
precondition(wide.information.rows == 4)
// A tall source must reclaim rows, not distort the raster or move the card
// unnecessarily. Same width and safe area, different negotiated source ratios.
let sample = [CGFloat(0.25),0.5,0.75,1,1.33,1.78,2.17].map { portrait(759,$0) }
for (previous,next) in zip(sample,sample.dropFirst()) {
 precondition(next.information.rows <= previous.information.rows)
}
let invalid=DerPlayHomeElasticLayout.resolve(aspect:.nan,columnWidth:0,safeWidth:.nan,safeHeight:.nan,cardHeight:168,informationRowHeight:.nan,maximumInformationRows:4,informationActions:0,vehicleHeight:.nan)
precondition(invalid.rowWidth==0 && invalid.rowAspect==1)
print("PASS: production Swift elastic layout, \(count) geometry and monotonic compression cases + invalid input")
print("Reference 393pt phone: portrait 830x1108 preview \(tall.rowWidth) x \(tall.rowWidth*tall.rowAspect), 9:16 preview \(narrow.rowWidth) x \(narrow.rowWidth*narrow.rowAspect)")
'''
assert shutil.which('swiftc'), 'Swift compiler required'
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'; p.write_text('import Foundation\nstruct DerPlayHomeElasticLayout: Equatable {'+model+swift)
 binary=Path(d)/'test'; subprocess.run(['swiftc',str(p),'-o',str(binary)],check=True,timeout=90);subprocess.run([str(binary)],check=True,timeout=20)
