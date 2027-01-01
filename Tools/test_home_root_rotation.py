#!/usr/bin/env python3
"""Static source and deterministic request-order model; not UIKit rendering."""
from pathlib import Path
import itertools
import sys
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[1]
host=(root/"App/DerPlay/UI/ReceiverViewController.swift").read_text()
shell=(root/"App/DerPlay/Coordinators/DerPlayShellCoordinator.swift").read_text()
glass=(root/"App/DerPlay/Views/DerPlayGlassUI.swift").read_text()
def part(s,a,b):
    return s.split(a,1)[1].split(b,1)[0]
show=part(host,"@objc private func showFullscreen()", "private func finishPendingRootFullscreenEntry")
assert "presentNativeFullscreen(mask: mask, zoom: true)" in show and "canUseNativeZoom" in show
assert "presentNativeFullscreen(mask: mask, zoom: false)" in show
assert "requestOrientation(mask" not in show and "pendingRootFullscreenEntry = (id: entry" not in show
native=part(host,"private func presentNativeFullscreen", "private func installNativeFullscreenSurface")
assert "homeContainer.alpha" not in native
assert "guard zoom else" not in native
assert native.index("coordinator.animate(alongsideTransition:") < native.index("self.installNativeFullscreenSurface(in: controller.view)")
nativeExit=part(host,"private func dismissNativeFullscreen", "private func cancelNativeDismissal")
assert "guard animated, let coordinator" in nativeExit
assert "self.restoreInlineVideoSurface()" in nativeExit
nativeFinish=part(host,"private func finishNativeFullscreen", "private func addFullscreenExitButton")
assert "homeContainer.alpha" not in nativeFinish
assert nativeFinish.index("restoreInlineVideoSurface()") < nativeFinish.index("reconcileHomeRootLayout()")
finish=part(host,"private func finishPendingRootFullscreenEntry", "private func restoreRootFullscreenOrientation")
assert "pendingRootFullscreenEntry?.id == entry, inlineGeometryTransitionID == nil" in finish
assert finish.index("mask.contains(current) else { return }") < finish.index("pendingRootFullscreenEntry = nil")
assert finish.index("reconcileHomeRootLayout()") < finish.index("mountRootFullscreen()")
mount=part(host,"private func mountRootFullscreen()", "private func presentNativeFullscreen")
assert "UIView.performWithoutAnimation" in mount
assert mount.index("NSLayoutConstraint.activate(fullscreenConstraints)") < mount.index("view.layoutIfNeeded()") < mount.index("updateFullscreenSurfaceGeometry()")
assert "requestOrientation(" not in mount
geometry=part(host,"private func updateFullscreenSurfaceGeometry(", "private func capturePhysicalSafeArea")
assert "container.bounds.width > 0, container.bounds.height > 0" in geometry
rotate=part(host,"override func viewWillTransition(to size:", "private func finishHomeRootTransition")
assert rotate.index("inlineGeometryTransitionID = id") < rotate.index("finishHomeLayoutForSystemTransition()")
assert "setLayoutReconciliationSuspended(true)" in rotate and "setDashboardRootTransitionActive(true)" in rotate
# Real hierarchy and fixed internal geometry rather than sibling animations.
assert "private let homeContainer = UIView()" in host
for child in ("derPlayTitle", "scroll", "controlCard", "playbackRow"):
    assert f"homeContainer.addSubview({child})" in host
assert "homeContainer.insertSubview(derPlayShell.persistentVideoHost, belowSubview: controlCard)" in host
assert "view.addSubview(homeContainer)" in host and "homeContainer.autoresizingMask = []" in host
assert "homeContainer.addSubview(backdrop.view)" in shell
assert "homeContainer.addSubview(connectionLayer)" in shell
assert "homeSafeAreaGuide.topAnchor" in host and "homeSafeAreaGuide.bottomAnchor" in host
sync=part(host,"private func syncHomeContainerGeometry()", "private func reconcileHomeRootLayout")
assert sync.index("guard !homeGeometryFrozen") < sync.index("homeContainer.frame = view.bounds") < sync.index("let insets = view.safeAreaInsets")
assert "constraint.constant = constant" in sync
assert rotate.index("finishHomeLayoutForSystemTransition()") < rotate.index("homeGeometryFrozen = true") < rotate.index("coordinator.animate(alongsideTransition:")
animation=part(rotate,"coordinator.animate(alongsideTransition:", "}, completion:")
assert "self.homeContainer.center = CGPoint" in animation
assert all(x not in animation for x in ("reconcileHomeRootLayout","layoutIfNeeded","bounds =","frame =","transform =","snapshot"))
assert "scroll.isScrollEnabled = false" in rotate and "homeContainer.isUserInteractionEnabled = false" in rotate
layout=part(host,"private func layoutPersistentVideoCard()", "private func refreshInlineInteraction")
assert "guard isViewLoaded, !homeGeometryFrozen, host.superview === homeContainer" in layout
assert "host.frame = homeContainer.bounds" in layout
receiver=host.split("final class ReceiverViewController:",1)[1]
didlayout=part(receiver,"override func viewDidLayoutSubviews()", "@objc private func connectionPlaybackTapped")
assert didlayout.index("guard !homeGeometryFrozen") < didlayout.index("syncHomeContainerGeometry()") < didlayout.index("layoutPersistentVideoCard()")
assert "self?.finishHomeRootTransition(id, cancelled: context.isCancelled)" in rotate
reconcile=part(host,"private func reconcileHomeRootLayout(", "// Preview-only Safe Area")
assert all(x in reconcile for x in ("updateHomeDashboardColumnWidth(viewportWidth: homeContainer.bounds.width)","applyHomePreviewPresentation(","layoutPersistentVideoCard()","reconcileRootTransitionLayout()"))
settle=part(host,"private func finishHomeRootTransition(", "private var usesLocalPhysicalSafeArea")
assert settle.index("setDashboardRootTransitionActive(false)") < settle.index("inlineGeometryTransitionID = nil") < settle.index("finishPendingRootFullscreenEntry(entry")
assert "guard inlineGeometryTransitionID == id" in settle
assert "ProcessInfo.processInfo.systemUptime >= entry.deadline" in settle
assert "rootTransitionLayoutActive = true" in glass
assert "private let previewMask = UIView()" in shell
assert "if alongsideRootTransition { apply() }" in shell
assert "alongsideRootTransition: inlineGeometryTransitionID != nil" not in host
assert settle.index("homeGeometryFrozen = false") < settle.index("reconcileHomeRootLayout()") < settle.index("inlineGeometryTransitionID = nil")
assert settle.index("inlineGeometryTransitionID = nil") < settle.index("homeVideoScroll?.isScrollEnabled = homeScrollWasEnabled") < settle.index("homeContainer.isUserInteractionEnabled = true")
assert "if rootTransitionActive { pendingContentLayout = true; return }" in shell
assert "if !active, pendingContentLayout" in shell
assert "pendingContentLayout = false\n            requestContentLayout()" in shell
exit=part(host,"private func exitFullscreen(animated:", "private func restoreInlineVideoSurface")
assert exit.index("restoreInlineVideoSurface()") < exit.index("reconcileHomeRootLayout()") < exit.index("restoreRootFullscreenOrientation()")
assert "updateVideoAspect()" not in exit
stop=part(host,"private func stop(reason:", "private func clearStartupHint")
assert "pendingRootFullscreenEntry = nil" in stop
assert "self.pendingRootFullscreenEntry != nil || self.inlineGeometryTransitionID != nil" in host
print("PASS: actual root UIKit coordinator wiring, single home layout, settled video handoff, inverse exit, stale request guards and existing same-orientation zoom (static)")

# Model the ordering contract of the guarded request/completion. A watchdog
# must not mount during an active rotation or after stop/new request.
class Model:
    def __init__(self):
        self.pending=None; self.rotation=None; self.active=True; self.target=False; self.mounts=[]
    def begin(self, n): self.pending=n; self.target=False
    def start_rotation(self,n):
        self.rotation=n
    def settle(self,n,target,expired=False):
        if self.rotation!=n:return
        self.rotation=None; self.target=target
        if self.pending is not None:self.finish(self.pending,expired)
    def finish(self,n,fallback=False):
        if self.pending!=n or self.rotation is not None:return
        if not (self.target or fallback):return
        self.pending=None
        if self.active:self.mounts.append(n)
    def stop(self):
        self.pending=None; self.active=False

m=Model();m.begin(1);m.start_rotation(10);m.finish(1,True);assert not m.mounts
m.settle(10,True);m.finish(1,True);assert m.mounts==[1]
m=Model();m.begin(1);m.start_rotation(10);m.settle(10,False);assert m.pending==1
m.start_rotation(11);m.settle(11,True);assert m.mounts==[1]
m=Model();m.begin(1);m.finish(1,True);assert m.mounts==[1] # request refused/no callback
m=Model();m.begin(1);m.start_rotation(10);m.finish(1,True);assert not m.mounts
m.settle(10,False,expired=True);assert m.mounts==[1] # deadline during rotation, not mid-frame
m=Model();m.begin(1);m.start_rotation(10);m.stop();m.settle(10,True);m.finish(1,True);assert not m.mounts
m=Model();m.begin(1);m.stop();m.active=True;m.begin(2);m.start_rotation(20);m.finish(1,True);m.settle(20,True);assert m.mounts==[2]
for order in itertools.permutations(("timeout","settle","duplicate")):
    m=Model();m.begin(1);m.start_rotation(10)
    for event in order:
        if event=="settle":m.settle(10,True)
        else:m.finish(1,event=="timeout")
    assert m.mounts==[1]
print("PASS: 12 model cases covering rotation, refusal, unrelated size, duplicate, stop and stale callbacks; device rendering NOT RUN")

# Model the geometry contract: transient root/safe-area callbacks cannot
# resize the live home composition. A cancelled or superseded rotation
# only reflows on the owning completion, using actual (not predicted) size.
class HomeGeometry:
    def __init__(self,size,insets):
        self.bounds=size; self.insets=insets; self.owner=None
        self.center=tuple(v/2 for v in size)
    def layout(self,size,insets):
        if self.owner is not None:return
        self.bounds=size; self.insets=insets; self.center=tuple(v/2 for v in size)
    def begin(self,token,target):
        self.owner=token; self.center=tuple(v/2 for v in target)
    def finish(self,token,size,insets):
        if self.owner!=token:return
        self.owner=None; self.layout(size,insets)
for source,target in [((393,852),(852,393)),((852,393),(393,852)),((834,1194),(1194,834))]:
    for cancel in (False,True):
        m=HomeGeometry(source,(59,0,34,0));m.begin(1,target)
        for transitional in [(0,0),target,source]:
            m.layout(transitional,(0,59,0,59))
            assert m.bounds==source and m.insets==(59,0,34,0)
            assert m.center==tuple(v/2 for v in target)
        m.begin(2,target);m.finish(1,target,(0,59,0,59));assert m.bounds==source
        final=source if cancel else target
        m.finish(2,final,(1,2,3,4));assert m.bounds==final and m.insets==(1,2,3,4)
print("PASS: 6 fixed-container geometry models, transient insets, stale completion and cancellation (not UIKit rendering)")
