#!/usr/bin/env python3
"""Verify measured preview curvature, full-size viewport and representative UI samples.
Python geometry/model and static wiring; compile the real Swift calculation if
swiftc is installed. Actual UIKit composition and device visuals remain separate.
Build170 intentionally replaces Build169's inset bezel with a calibrated clip.
"""
from pathlib import Path
import math
import random
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
shell = (root / "App/DerPlay/Coordinators/DerPlayShellCoordinator.swift").read_text()
host = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
assert "static func previewCornerRadius(" in shell
fit = shell.split("    static func previewCornerRadius(", 1)[1].split("    // The same circular radius", 1)[0]
assert "let sourceRadius = 62 * min(1, min(sourceSize.width, sourceSize.height) / 870)" in fit
assert "let scale = min(width / sourceSize.width, height / sourceSize.height)" in fit
assert "return min(limit, sourceRadius * scale)" in fit
assert "return min(limit, shorter * 0.05)" in fit
visible = shell.split("func setLivePreviewVisible(", 1)[1].split("func installBackdrop", 1)[0]
assert "inlineVideoShadow.backgroundColor = .clear" in visible
assert "inlineVideoShadow.layer.cornerCurve = .circular" in visible
assert "visible ? 0 :" not in visible
frame = shell.split("func updatePreviewCornerRadius(", 1)[1].split("func setLivePreviewVisible(", 1)[0]
assert "maximumRadius: homePreviewMaximumRadius" in frame
assert "idlePreview.layer.cornerRadius = rowRadius" in frame
assert "inlineVideoShadow.layer.cornerRadius = rowRadius" in frame
assert "idlePreview.layer.cornerCurve = .circular" in shell
assert "if !running || !displayedVideo || sourceSize == nil" in host
assert "plannedHomePreviewOperation(for: plan)" in host
assert "UIBezierPath(roundedRect: inlineVideoShadow.bounds, cornerRadius: rowRadius)" in frame
layout = host.split("private func layoutPersistentVideoCard()", 1)[1].split("private func refreshInlineInteraction", 1)[0]
assert "let radius = derPlayShell.updatePreviewCornerRadius(cardSize: target.size, sourceSize: sourceSize)" in layout
assert "inlineVideoContainer.layer.cornerRadius = radius" in layout
assert "inlineVideoContainer.bounds = CGRect(origin: .zero, size: target.size)" in layout
assert "inlineVideoContainer.center = CGPoint(x: target.midX, y: target.midY)" in layout
assert "sourceSize = CGSize(width: operation.operation.width, height: operation.operation.height)" in layout
assert "sourceSize = CGSize(width: source.height, height: source.width)" in layout
assert ".centerOffset(cardSize: inlineVideoContainer.bounds.size)" in layout
assert "host.visibleRect(of: inlineVideoContainer)" in layout
assert "host.convert($0, to: inlineVideoContainer).intersection(inlineVideoContainer.bounds)" in layout
assert "inlineVideoContainer.layer.cornerCurve = .circular" in host
assert "inlineVideoContainer.clipsToBounds = true" in host
assert "cornerRadius: 22" in host
print("PASS: matched mask/shadow, full-size viewport, no bezel, rotation/crop geometry and existing touch mapping")

def model(w,h,sw,sh,cap=22):
    if not all(math.isfinite(n) and n>0 for n in (w,h,cap)):
        return 0.
    limit=min(cap,min(w,h)/2)
    if sw is None or sh is None or not all(math.isfinite(n) and n>0 for n in (sw,sh)):
        return min(limit,min(w,h)*.05)
    return min(limit,62*min(1,min(sw,sh)/870)*min(w/sw,h/sh))

def inside_corner(x,y,r):
    return math.hypot(max(0,r-x),max(0,r-y)) <= r+1e-8

# Screenshot A: viewport 867x646 at origin 39,286; use the earlier logged
# same-aspect 1658x1234 as a calibration reference, not a verified session pin.
# The measured dock edge samples are from the actual uploaded image gradients.
pixel_per_pt=867/361
r=model(867,646,1658,1234,22*pixel_per_pt)
assert 32<r<33
dock_top=[(59,296),(54,299),(51,302),(49,305),(48,308)]
dock_bottom=[(46,904),(46,907),(48,910),(49,913),(52,916),(56,919),(60,922)]
panel_top_right=[(878,293),(886,296),(891,299),(894,302),(899,308),(900,311)]
samples=[(x-39,y-286) for x,y in dock_top]+[(x-39,932-y) for x,y in dock_bottom]+[(906-x,y-286) for x,y in panel_top_right]
assert all(inside_corner(x,y,r) for x,y in samples)
assert any(not inside_corner(x,y,22*pixel_per_pt) for x,y in samples)
# B: 2048x944 screenshot; same-aspect earlier 1886x870 calibration reference.
# At the component's top gap 13px, 62 source px is less than the
# measured ~59px inner arc + 13px wallpaper.
r2=model(2048,944,1886,870,200)
assert 67<r2<68 and r2<59+13
print(f"PASS: sample A ({r:.2f} screenshot px/{r/pixel_per_pt:.2f} preview pt), {len(samples)} measured boundary points retained; old 22pt cuts samples")
print(f"PASS: sample B ({r2:.2f} screenshot px), below estimated concentric bound 72px")

cases=[(361,269.0,1658,1234),(361,166.5,1886,870),(269.0,361,1234,1658),
       (360,90,1920,480),(90,360,480,1920),(720,405,1920,1080),(1,1,320,320),
       (6,150,320,800),(150,6,800,320)]
rng=random.Random(170)
cases += [(rng.uniform(.1,1000),rng.uniform(.1,1000),rng.uniform(1,8192),rng.uniform(1,8192)) for _ in range(1000)]
for w,h,sw,sh in cases:
    v=model(w,h,sw,sh)
    assert 0<v<=min(22,min(w,h)/2)
    assert math.isclose(v,model(h,w,sh,sw),rel_tol=1e-12)
    assert v<=min(w,h)*62/870+1e-8
assert model(0,1,1,1)==0 and model(1,0,1,1)==0
assert model(361,200,None,None)==10
assert model(361,200,float("nan"),100)==10
print(f"PASS: geometric model, {len(cases)} source/card sizes, rotation invariance and conservative small-raster bounds")

if shutil.which("swiftc"):
    swift_cases=",\n".join(f"({w!r}, {h!r}, {sw!r}, {sh!r}, {model(w,h,sw,sh)!r})" for w,h,sw,sh in cases[:9])
    src='import Foundation\nenum Fit {\n    static func previewCornerRadius('+fit+'\n}\n'
    src+=f'''let cases: [(CGFloat,CGFloat,CGFloat,CGFloat,CGFloat)] = [{swift_cases}]
for (w,h,sw,sh,wanted) in cases {{
 let r = Fit.previewCornerRadius(cardSize: CGSize(width:w,height:h),sourceSize: CGSize(width:sw,height:sh),maximumRadius:22)
 precondition(abs(r-wanted)<1e-8)
 let rotated = Fit.previewCornerRadius(cardSize: CGSize(width:h,height:w),sourceSize: CGSize(width:sh,height:sw),maximumRadius:22)
 precondition(abs(r-rotated)<1e-8)
}}
precondition(Fit.previewCornerRadius(cardSize:.zero,sourceSize:nil,maximumRadius:22)==0)
precondition(Fit.previewCornerRadius(cardSize:CGSize(width:361,height:200),sourceSize:nil,maximumRadius:22)==10)
print("PASS: actual compiled Swift radius")
'''
    with tempfile.TemporaryDirectory() as tmp:
        p=Path(tmp)/"main.swift";binary=Path(tmp)/"test";p.write_text(src)
        subprocess.run(["swiftc",str(p),"-o",str(binary)],check=True)
        subprocess.run([str(binary)],check=True)
else:
    print("NOT RUN: Swift calculation and UIKit rendering (swiftc unavailable)")
