#!/usr/bin/env python3
"""Static production wiring and standalone geometry model; Swift smoke is separate."""
from pathlib import Path
import math
import random
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
host = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
adapter = (root / "App/DerPlay/Adapters/DerPlayGeometryAdapter.swift").read_text()
wire = (root / "App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift").read_text()
crop = adapter.split("static func safeAreaPreview(", 1)[1].split("struct StartupOperation", 1)[0]
assert "localOnly" not in crop and "sharedWallpaper" not in crop and "reservedStrip" not in crop
assert "area.rect(width: width, height: height)" in crop
assert crop.index("if area.isFull") < crop.index("if let override")
assert "local.width >= 320, local.height >= 320" in crop
assert "raster.contains(" in crop and "override.isApplicable(to: area, width: width, height: height)" in crop
assert "let explicit = override.safeArea" in crop and "rect != raster" in crop
# Ensure the preview selection remains aligned with the existing wire declaration.
assert wire.index("if config.viewArea.isFull") < wire.index("if let override")
assert "local.width >= 320, local.height >= 320" in wire
assert "override.isApplicable(to: config.viewArea, width: config.width, height: config.height)" in wire
assert "if let rect = override.safeArea" in wire
assert host.count("captureSessionPreviewCrop(config)") == 2
assert "sessionPreviewCrop = nil" in host
assert host.count("captureSessionPreviewCrop(prepared)") == 2
first_frame = host.split("if !self.displayedVideo, queuedPicture", 1)[1].split("if geometryChanged", 1)[0]
assert "self.sessionPreviewCrop == nil ||" in first_frame
assert "self.eligibleInlineOperation != nil && self.appliedInlineOperation == self.eligibleInlineOperation" in first_frame
assert "self.derPlayShell.setLivePreviewVisible(cropReady)" in first_frame
assert "self.inlineVideoContainer.isHidden = !cropReady" in first_frame
assert "setLivePreviewVisible(true)" not in first_frame
capture = host.split("private func captureSessionPreviewCrop(",1)[1].split("private func configureDisplay",1)[0]
assert all(x in capture for x in ("config.viewArea", "config.protocolAreaOverride", "local: measured", "config.localProtocolSafeArea.flatMap", "local.isValid(canvasWidth: config.width, canvasHeight: config.height)", "x: local.x, y: local.y, width: local.width, height: local.height", "config.width", "config.height"))
eligible = host.split("private var eligibleInlineOperation:",1)[1].split("// Waiting-card",1)[0]
assert "let operation = sessionPreviewCrop" in eligible
assert "operation.matches(raster: videoSurface.reportedVideoRaster" in eligible
assert "if running, let operation = sessionPreviewCrop { return operation.previewAspect }" in host
assert "animated: homeDashboardCanAnimateContent && !cropChanged" in host
layout = host.split("private func layoutPersistentVideoCard()",1)[1].split("private func refreshInlineInteraction",1)[0]
assert "waitingForSafeArea = sessionPreviewCrop != nil && (eligibleInlineOperation == nil || appliedInlineOperation != eligibleInlineOperation)" in layout
assert "inlineVideoContainer.isHidden = waitingForSafeArea" in layout
assert "derPlayShell.setLivePreviewVisible(!waitingForSafeArea)" in layout
assert "fullscreenContainer == nil, running, displayedVideo" in layout
assert "host.setPreviewViewport(inlineVideoContainer.isHidden" in layout
assert "min(target.width, target.height / aspect)" in layout
assert "let height = width * aspect" in layout
assert "operation.previewPlacement(rotated: inlinePreviewRotated)" in layout
assert "host.convert($0, to: inlineVideoContainer).intersection(inlineVideoContainer.bounds)" in layout
# BMS floating/reserved preview output was explicitly retired in pending Build288.
# Preserve the independent Safe Area path and require no BMS preview suppression hook.
assert "antBMS.setPreviewCardSuppressed" not in host and "antBMS.setLocalComposition" not in host
assert "previewCrop.previewPlacement(rotated: rotated)" in adapter
assert "previewCrop.matches(raster: raster, presentation: presentation)" in adapter
assert "FullscreenSafeAreaGeometry.matchesProtocolRaster(raster, width: width, height: height)" in adapter
assert "relativeTolerance: 0.000001" in adapter
print("PASS: both session start paths, all-mode Safe Area, wire precedence, mismatch waiting, existing touch mapping and retired BMS preview isolation (static)")

# Independent geometry oracle: inverse-transform all four card corners into the
# full-raster coordinate system. They must land on the Safe Area, not on margins.
rng = random.Random(171)
cases = [(2556,1178,177,0,2202,1178), (1920,1080,144,0,1632,1080), (1920,1080,100,40,1700,980),
         (1886,870,142,0,1602,870), (1000,1600,20,80,960,1440),
         (848,480,0,0,848,450)]
for _ in range(1000):
    w,h=rng.randint(320,3840),rng.randint(320,2160)
    x,y=rng.randrange(w-319),rng.randrange(h-319)
    cw,ch=rng.randint(320,w-x),rng.randint(320,h-y)
    cases.append((w,h,x,y,cw,ch))
checks=0
for w,h,x,y,cw,ch in cases:
    for rotated in (False,True):
        scale=rng.uniform(.05,2)
        cardw,cardh=(ch*scale,cw*scale) if rotated else (cw*scale,ch*scale)
        cx,cy=x+cw/2,y+ch/2
        mx,my=w/cw,h/ch
        ox=cardw*((cy-h/2)/ch if rotated else (w/2-cx)/cw)
        oy=cardh*((w/2-cx)/cw if rotated else (h/2-cy)/ch)
        sw=(cardh if rotated else cardw)*mx
        sh=(cardw if rotated else cardh)*my
        points=[]
        for px,py in ((0,0),(cardw,0),(0,cardh),(cardw,cardh)):
            dx,dy=px-cardw/2-ox,py-cardh/2-oy
            ix,iy=(dy,-dx) if rotated else (dx,dy)
            points.append(((ix+sw/2)/sw*w,(iy+sh/2)/sh*h))
        expected=[(x,y),(x+cw,y),(x,y+ch),(x+cw,y+ch)]
        assert all(any(math.isclose(p[0],q[0],abs_tol=1e-8) and math.isclose(p[1],q[1],abs_tol=1e-8) for q in points) for p in expected)
        checks+=1
print(f"PASS: {checks} independent crop/quarter-turn models, full-raster touch mapping")

# A compressed row must fit the complete selected picture, not enlarge/crop it.
for w,h in [(361,166),(361,194),(720,200),(200,720)]:
    for aspect in (870/1886,870/1624,1886/870):
        fitted_w=min(w,h/aspect); fitted_h=fitted_w*aspect
        assert fitted_w <= w+1e-9 and fitted_h <= h+1e-9
        assert math.isclose(fitted_h/fitted_w,aspect)
print("PASS: 12 preview aspect-fit cases, including reported device geometry")
