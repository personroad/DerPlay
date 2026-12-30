#!/usr/bin/env python3
"""Home-only local radius regression, not an inference of source corner pixels."""
from pathlib import Path
import math,random,shutil,subprocess,sys,tempfile
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[1]
shell=(root/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
fit=shell.split('    static func previewCornerRadius(',1)[1].split('    // The same circular radius',1)[0]
assert 'sourceSize' not in fit and 'sourceRadius' not in fit
assert 'return min(maximumRadius, min(width, height) * 0.07)' in fit
frame=shell.split('func updatePreviewCornerRadius(',1)[1].split('func setLivePreviewVisible(',1)[0]
assert 'sourceSize' not in frame and 'maximumRadius: homePreviewMaximumRadius' in frame
assert 'idlePreview.layer.cornerRadius = rowRadius' in frame and 'inlineVideoShadow.layer.cornerRadius = rowRadius' in frame
assert 'UIBezierPath(roundedRect: surface.bounds, cornerRadius: radius)' in frame
assert 'inlineVideoShadow.layer.shadowPath' not in shell
assert 'target.intersection(viewport)' in frame
assert 'surface.alpha = max(0, min(1, (fraction - 0.92) / 0.08))' in frame
assert 'idlePreview.layer.cornerCurve = .circular' in shell and 'inlineVideoShadow.layer.cornerCurve = .circular' in shell
layout=host.split('private func layoutPersistentVideoCard()',1)[1].split('private func refreshInlineInteraction',1)[0]
for item in ('let radius = derPlayShell.updatePreviewCornerRadius(cardSize: target.size)', 'inlineVideoContainer.layer.cornerRadius = radius','inlineVideoContainer.bounds = CGRect(origin: .zero, size: target.size)','inlineVideoContainer.center = CGPoint(x: target.midX, y: target.midY)', '.centerOffset(cardSize: inlineVideoContainer.bounds.size)', 'host.visibleRect(of: inlineVideoContainer)', 'host.convert($0, to: inlineVideoContainer).intersection(inlineVideoContainer.bounds)', 'let width = min(target.width, target.height / aspect)'):
    assert item in layout,item
assert 'inlineVideoContainer.clipsToBounds = true' in host and 'inlineVideoContainer.layer.cornerCurve = .circular' in host
assert 'videoSurface.layer.cornerRadius =' not in host and 'videoSurface.layer.mask =' not in host
for start,end in [('private func mountRootFullscreen()', 'private func presentNativeFullscreen'),('private func installNativeFullscreenSurface(in container: UIView)', 'private func dismissNativeFullscreen')]:
    f=host.split(start,1)[1].split(end,1)[0]
    assert 'videoSurface.removeFromSuperview()' in f and 'container.addSubview(videoSurface)' in f
    assert 'setPreviewInteractionViewport(nil)' in f
    assert 'updatePreviewCornerRadius' not in f and 'layer.cornerRadius =' not in f
surface=(root/'App/H264Surface.swift').read_text()
assert 'display.videoGravity = .resizeAspect' in surface and 'cornerRadius' not in surface
print('PASS: preview-only radius, same idle/live policy, full viewport/crop/touch wiring and fullscreen ownership')
def model(w,h,cap=22):
    return min(cap,min(w,h)*.07) if all(math.isfinite(x) and x>0 for x in (w,h,cap)) else 0
rng=random.Random(252)
cases=[(361,203),(361,176.4),(361,269),(269,361),(360,90),(90,360),(720,405),(1,1),(6,150),(150,6)]
cases += [(rng.uniform(.1,1000),rng.uniform(.1,1000)) for _ in range(1000)]
for w,h in cases:
    v=model(w,h); assert 0<v<=min(22,min(w,h)/2); assert v==model(h,w)
assert model(0,1)==0 and model(float('nan'),1)==0 and model(2,2,0)==0
print(f'PASS: {len(cases)} model cases, bounded and rotation invariant')
if not shutil.which('swiftc'): raise SystemExit('Swift compiler required')
# Compile the actual production function and exercise the same generated cases in Swift.
rows=',\n'.join(f'({w!r},{h!r},{model(w,h)!r})' for w,h in cases)
src='import Foundation\nenum Fit {\n static func previewCornerRadius('+fit+'\n}\n'
src+='let cases: [(CGFloat,CGFloat,CGFloat)] = [\n'+rows+'\n]\n'
src+=r'''for (w,h,wanted) in cases {
 let v=Fit.previewCornerRadius(cardSize:CGSize(width:w,height:h),maximumRadius:22)
 precondition(abs(v-wanted)<1e-8)
 precondition(v==Fit.previewCornerRadius(cardSize:CGSize(width:h,height:w),maximumRadius:22))
}
precondition(Fit.previewCornerRadius(cardSize:.zero,maximumRadius:22)==0)
precondition(Fit.previewCornerRadius(cardSize:CGSize(width:CGFloat.nan,height:20),maximumRadius:22)==0)
precondition(Fit.previewCornerRadius(cardSize:CGSize(width:20,height:20),maximumRadius:0)==0)
print("PASS: actual Swift radius, \(cases.count) geometries and invalid inputs")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(src); b=Path(tmp)/'test'
    subprocess.run(['swiftc',str(p),'-o',str(b)],check=True,timeout=90)
    subprocess.run([str(b)],check=True,timeout=15)
