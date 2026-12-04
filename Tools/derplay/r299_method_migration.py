"""Reviewed native-UIKit successor of R253 method guards.

Old source is verified against its original digest, never replaced by a new
historical hash. Current method checks protect the replacement integration;
these are source checks, not device/animation acceptance.
"""
from functools import lru_cache
from pathlib import Path
import hashlib, json, re, tempfile, subprocess

ROOT = Path(__file__).resolve().parents[2]
SOURCE = 'App/ReceiverViewController.swift'


def contains(test, body, *tokens):
    for token in tokens:
        test.assertIn(token, body)


def ordered(test, body, *tokens):
    contains(test, body, *tokens)
    positions = [body.index(token) for token in tokens]
    test.assertEqual(positions, sorted(positions), tokens)


def absent(test, body, *tokens):
    for token in tokens:
        test.assertNotIn(token, body)


def r307_controller(text):
    """Compatibility name: return the current controller, not reconstructed R307 source."""
    return text


def check_oem_exit(test, text, extract):
    show = extract(text, 'showFullscreen')
    handler = extract(text, 'handleCarPlayVehicleButtonRequest')
    ordered(test, show, 'guard sessionHasVehicleButton else { return }',
            'controller.preferredTransition = .zoom(options: options)', 'present(controller, animated: true)')
    contains(test, show, 'options.interactiveDismissShouldBegin = { _ in false }')
    contains(test, text.split('private final class NativeVideoFullscreenController:', 1)[1], 'isModalInPresentation = true')
    absent(test, text, 'fullscreenButton', 'previewFullscreenTimer', 'refreshPreviewFullscreenButton', 'hidePreviewFullscreenButton')
    contains(test, handler, 'vehicleButtonEnabled: sessionHasVehicleButton', 'case .enter:', 'showFullscreen()',
             'case .exit:', 'exitFullscreenAnimated()', 'case .ignore:')
    contains(test, extract(text, 'exitFullscreenAnimated'), 'dismissNativeFullscreen(animated: true)')
    absent(test, text, 'fullscreenExitButton', 'addFullscreenExitButton', 'refreshFullscreenExitButton',
           'fullscreenFadeTimer', 'allowsNativeZoomDismissal', '#selector(exitFullscreenAnimated)')


def check_entry(test, text, extract):
    show = extract(text, 'showFullscreen')
    contains(test, show, 'guard running, displayedVideo, fullscreenContainer == nil',
             'NativeVideoFullscreenController(orientationMask: mask)',
             'controller.preferredTransition = .zoom(options: options)',
             'return self.inlineVideoContainer', 'self.fullscreenController === controller',
             'self.fullscreenStopPending || !self.displayedVideo')
    ordered(test, show, 'videoSurface.releaseAllTouches()', 'videoSurface.isUserInteractionEnabled = false',
            'controller.entryWillAppear =', 'present(controller, animated: true)')
    entry = extract(text, 'coordinateNativeZoomEntry')
    ordered(test, entry, 'coordinator.animate(alongsideTransition:', 'self.fullscreenEntryID == id',
            'self.fullscreenController === controller', 'self.installFullscreenSurface(in: controller.view)')
    contains(test, entry, 'context.isCancelled', 'self.abortNativeFullscreenEntry(id, controller: controller)')
    presentation_completion = show.split('present(controller, animated: true)', 1)[1]
    ordered(test, presentation_completion, 'self.installFullscreenSurface(in: container)', 'self.fullscreenEntryID = nil',
            'self.updateFullscreenSurfaceGeometry(force: true)', 'self.refreshFullscreenInteraction()')
    absent(test, show+entry, 'UIView.animate(', 'snapshotView(', 'displayedPixelBuffer(', 'H264Surface(')


def check_rotation(test, text, extract):
    native = text.split('private final class NativeVideoFullscreenController:', 1)[1]
    contains(test, text, 'guard let controller = fullscreenController, fullscreenExitRotationID == nil else { return .portrait }',
             'UIInterfaceOrientationMask.portrait.union(controller.orientationMask)')
    contains(test, native, 'modalPresentationStyle = .fullScreen',
             'supportedInterfaceOrientations: UIInterfaceOrientationMask { orientationMask }',
             'override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation')
    transition = extract(text, 'viewWillTransition')
    ordered(test, transition, 'inlineGeometryTransitionID = id', 'refreshInlineInteraction()',
            'coordinator.animate(alongsideTransition:', 'self.inlineGeometryTransitionID == id',
            'self.updateVideoAspect()', 'self.view.layoutIfNeeded()', 'self.updateInlinePreviewShadow()')
    contains(test, transition, 'self.inlineGeometryTransitionID == id', 'self.finishInlineGeometryTransition(id)',
             'if !registered {', 'finishInlineGeometryTransition(id)',
             'if !rootFullscreenTransition { self.updateVideoAspect() }')
    ordered(test, extract(text, 'finishInlineGeometryTransition'), 'guard inlineGeometryTransitionID == id',
            'updateVideoAspect()', 'view.layoutIfNeeded()', 'updateInlinePreviewShadow()',
            'inlineGeometryTransitionID = nil', 'refreshInlineInteraction()',
            'connectionControlLayer?.setLayoutReconciliationSuspended(keepControlLayerFrozen)',
            'scheduleLocalCalibrationResumeIfNeeded()')
    # R445 keeps the backdrop mounted throughout native rotation.
    absent(test, transition, 'homeBackdropController?.view.isHidden =', 'animateRootCardWithoutRotation(id: transition)')
    contains(test, text, 'homeVisualContainer.insertSubview(backdrop.view, at: 0)')
    ordered(test, transition, 'coordinator.animate(alongsideTransition:', 'self.applyRootFullscreenRotationDestination()', 'self.finishInlineGeometryTransition(id)')
    nt = extract(native, 'viewWillTransition')
    ordered(test, nt, 'geometryTransitionID = id', 'geometryTransitioning = true', 'geometryTransitionChanged?()',
            'coordinator.animate(alongsideTransition:', 'self?.layoutChanged?()', 'self?.view.layoutIfNeeded()')
    contains(test, nt, 'self?.finishGeometryTransition(id)', 'if !registered { finishGeometryTransition(id) }')
    ordered(test, extract(native, 'finishGeometryTransition'), 'guard geometryTransitionID == id',
            'geometryTransitioning = false', 'layoutChanged?()', 'geometryTransitionChanged?()')
    gate = extract(text, 'refreshFullscreenInteraction')
    contains(test, gate, '!controller.geometryTransitioning', 'fullscreenEntryID == nil', 'fullscreenExitRotationID == nil')


def check_return(test, text, extract):
    user = extract(text, 'exitFullscreenAnimated')
    contains(test, user, 'fullscreenEntryID == nil, fullscreenExitRotationID == nil',
             'fullscreenController?.geometryTransitioning != true', 'dismissNativeFullscreen(animated: true)')
    dismiss = extract(text, 'dismissNativeFullscreen')
    ordered(test, dismiss, 'fullscreenExitRotationID = exitID', 'videoSurface.releaseAllTouches()',
            'videoSurface.isUserInteractionEnabled = false',
            'updateVideoAspect()', 'view.layoutIfNeeded()', 'updateInlinePreviewShadow()', 'controller.dismiss(animated: animated)')
    callback = dismiss.split('let registered = controller.transitionCoordinator?.animate(alongsideTransition:', 1)[1]
    animation, completion = callback.split('}, completion:', 1)
    contains(test, animation, 'context.viewController(forKey: .from) === controller', 'self.prepareNativeZoomReturn(exitID, controller: controller)')
    absent(test, completion, 'prepareNativeZoomReturn(')
    contains(test, completion, 'context.isCancelled', 'self.cancelNativeFullscreenDismissal(exitID, controller: controller,')
    handoff = extract(text, 'prepareNativeZoomReturn')
    contains(test, handoff, 'fullscreenExitRotationID == id, fullscreenController === controller',
             'videoSurface.superview === controller.view, running, displayedVideo', '!fullscreenStopPending')
    ordered(test, handoff, 'updateVideoAspect()', 'view.layoutIfNeeded()', 'updateInlinePreviewShadow()',
            'NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)', 'fullscreenSurfaceConstraints = []', 'restoreInlineVideoSurface()')
    tail = handoff.split('restoreInlineVideoSurface()', 1)[1]
    ordered(test, tail, 'view.layoutIfNeeded()', 'updateInlinePreviewShadow()')
    absent(test, handoff, 'snapshotView(', 'UIGraphicsImageRenderer(', 'H264Surface(', 'UIView.animate(', 'videoSurface.reset()', 'fullscreenExitRotationID = nil')
    inline = extract(text, 'updateInlineSurfaceGeometry')
    contains(test, inline, 'guard (fullscreenContainer == nil || fullscreenExitRotationID != nil)',
             'videoSurface.superview === inlineVideoContainer else { return }',
             'NSLayoutConstraint.activate(inlineVideoConstraints)')
    gate = extract(text, 'refreshInlineInteraction')
    contains(test, gate, 'guard fullscreenContainer == nil, videoSurface.superview === inlineVideoContainer',
             'inlineGeometryTransitionID == nil && !inlinePortraitRecoveryPending', 'fullscreenExitRotationID == nil')
    ordered(test, dismiss, 'self.restoreInlineVideoSurface()', 'self.updateVideoAspect()', 'self.view.layoutIfNeeded()',
            'self.updateInlinePreviewShadow()', 'self.fullscreenExitRotationID = nil', 'self.refreshInlineInteraction()')
    contains(test, dismiss, 'self.inlinePortraitRecoveryPending = recoveryScene?.interfaceOrientation.isLandscape == true',
             'scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))',
             'if self.videoSurface.superview !== self.inlineVideoContainer')
    absent(test, dismiss, 'UIView.animate(', 'videoSurface.isUserInteractionEnabled = true')


def check_cancel(test, text, extract):
    dismiss = extract(text, 'dismissNativeFullscreen')
    contains(test, dismiss, 'context.isCancelled', 'context.viewController(forKey: .from) === controller',
             'self.fullscreenExitRotationID == exitID', 'self.fullscreenController === controller')
    cancel = extract(text, 'cancelNativeFullscreenDismissal')
    ordered(test, cancel, 'guard fullscreenExitRotationID == id, fullscreenController === controller',
            'controller.layoutChanged = layoutChanged', 'controller.geometryTransitionChanged = geometryTransitionChanged',
            'if videoSurface.superview !== controller.view', 'installFullscreenSurface(in: controller.view)',
            'updateFullscreenSurfaceGeometry(force: true)', 'controller.view.layoutIfNeeded()',
            'fullscreenExitRotationID = nil', 'refreshFullscreenInteraction()')
    contains(test, cancel, 'fullscreenStopPending || !running || !displayedVideo', 'self.hideFullscreen()')
    gate = extract(text, 'refreshFullscreenInteraction')
    contains(test, gate, 'let enabled = running && displayedVideo', '!controller.geometryTransitioning',
             '!fullscreenStopPending', 'videoSurface.superview === fullscreenContainer',
             'videoSurface.isUserInteractionEnabled = enabled')
    abort = extract(text, 'abortNativeFullscreenEntry')
    ordered(test, abort, 'guard fullscreenEntryID == id, fullscreenController === controller',
            'fullscreenContainer = nil', 'restoreInlineVideoSurface()', 'view.layoutIfNeeded()',
            'fullscreenEntryID = nil', 'refreshInlineInteraction()')


def check_cleanup(test, text, extract):
    hide = extract(text, 'hideFullscreen')
    ordered(test, hide, 'if fullscreenEntryID != nil || fullscreenExitRotationID != nil',
            'fullscreenStopPending = true', 'refreshFullscreenInteraction()', 'dismissNativeFullscreen(animated: false)')
    show = extract(text, 'showFullscreen')
    contains(test, show, 'self.fullscreenEntryID == entryID', 'self.fullscreenController === controller',
             'self.fullscreenStopPending || !self.displayedVideo', 'self.hideFullscreen()')
    dismiss = extract(text, 'dismissNativeFullscreen')
    contains(test, dismiss, 'let alreadyDetached = controller.presentingViewController == nil',
             'controller.viewIfLoaded?.window == nil', 'if alreadyDetached', 'finishDismissal(self, controller)',
             'if !registered', 'self.fullscreenExitRotationID == exitID', 'self.fullscreenController === controller',
             'self.pictureInPicture.sourceMayBeReady()')
    ordered(test, dismiss, 'NSLayoutConstraint.deactivate(self.fullscreenSurfaceConstraints)',
            'self.fullscreenSurfaceConstraints = []', 'self.fullscreenContainer = nil',
            'self.fullscreenController = nil', 'self.restoreInlineVideoSurface()', 'self.fullscreenExitRotationID = nil',
            'self.refreshInlineInteraction()')
    stop = extract(text, 'stop')
    ordered(test, stop, 'videoSurface.releaseAllTouches()', 'videoSurface.isUserInteractionEnabled = false',
            'running = false', 'hideFullscreen()', 'displayedVideo = false', 'videoSurface.reset()')
    for name in ('refreshInlineInteraction', 'refreshFullscreenInteraction'):
        contains(test, extract(text, name), 'let enabled = running && displayedVideo', 'fullscreenExitRotationID == nil')


def check_geometry(test, text, extract):
    show = extract(text, 'showFullscreen')
    install = extract(text, 'installFullscreenSurface')
    contains(test, show, 'self?.updateFullscreenSurfaceGeometry()',
             'self.updateFullscreenSurfaceGeometry(force: true)')
    check_oem_exit(test, text, extract)
    ordered(test, install, 'NSLayoutConstraint.deactivate(inlineVideoConstraints)',
            'NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)', 'videoSurface.transform = .identity',
            'NSLayoutConstraint.activate(fullscreenSurfaceConstraints)', 'updateFullscreenSurfaceGeometry(force: true)',
            'container.layoutIfNeeded()')
    for edge in ('leading','trailing','top','bottom'):
        contains(test, install, f'videoSurface.{edge}Anchor.constraint(equalTo: container.{edge}Anchor')
    update = extract(text, 'updateFullscreenSurfaceGeometry')
    contains(test, update, 'videoSurface.superview === container', 'fullscreenSurfaceConstraints.count == 4',
             'let insets = fullscreenVideoInsets(in: container)', 'constraint.constant = value')
    insets = extract(text, 'fullscreenVideoInsets')
    contains(test, insets, 'guard usesLocalPhoneAutoGeometry, !localFullCanvasRasterMatches else { return .zero }',
             'FullscreenSafeAreaGeometry.plan(', 'container.safeAreaInsets')
    absent(test, text, 'fullscreenExitButton', 'addFullscreenExitButton', 'refreshFullscreenExitButton')
    contains(test, extract(text,'configureDisplay'), 'if usesLocalPhoneAutoGeometry, plan.localSafeAreaUsed',
             'config.localProtocolSafeArea = localDisplayEvidence?.protocolSafeArea')
    # R378: retain the measured-only gate and additionally require the effective
    # protocol decision to preserve the measured protection (behavior in wire smoke).
    contains(test, extract(text,'toggleReceiver'), 'let measured = config.localProtocolSafeArea.map',
             'let dynamic = config.dynamicDisplayProfile != nil',
             'CarPlayGeometryWire.decide(config.officialGeometrySnapshot,',
             'localFullCanvasActive = CarPlayGeometryWire.permitsLocalFullCanvas(measured: measured,',
             'width: config.width, height: config.height, decision: decision, dynamic: dynamic)')
    contains(test, extract(text,'stop'), 'localFullCanvasActive = false')


def check_corners(test, text, extract):
    contains(test, text, 'inlineVideoContainer.clipsToBounds = true', 'inlineVideoContainer.layer.cornerCurve = .continuous')
    contains(test, extract(text,'showFullscreen'), 'return self.inlineVideoContainer', 'controller.preferredTransition = .zoom(options: options)')
    for name in ('installFullscreenSurface','abortNativeFullscreenEntry','dismissNativeFullscreen'):
        body = extract(text,name)
        contains(test, body, 'videoSurface.layer.cornerRadius = 0', 'videoSurface.clipsToBounds = false')
    restore = extract(text,'restoreInlineVideoSurface')
    contains(test, restore, 'videoSurface.superview !== inlineVideoContainer',
             'inlineVideoContainer.addSubview(videoSurface)', 'updateInlineSurfaceGeometry()')
    contains(test, extract(text,'cancelNativeFullscreenDismissal'), 'installFullscreenSurface(in: controller.view)')


# Named, reviewed migration only. Removed helpers must be absent and their
# replacement contract must pass. Unrelated methods retain original hashes.
MIGRATIONS = {
    'toggleReceiver': (), 'stop': (check_cleanup,), 'configureDisplay': (check_geometry,),
    'showFullscreen': (check_entry, check_geometry), 'hideFullscreen': (check_cleanup,),
    'viewWillTransition': (check_rotation,), 'setFullscreenTransitionGeometry': (check_geometry, check_return),
    'expandFullscreenSurface': (check_geometry,), 'animateFullscreenEntry': (check_entry,),
    'finishFullscreenEntry': (check_entry, check_corners), 'exitFullscreenAnimated': (check_return,),
    'animateFullscreenReturn': (check_return, check_corners),
    'captureLocalDisplayEvidence': (), 'updateVideoAspect': (),
    'prepareCoordinatedFullscreenReturn': (check_return,), 'cancelCoordinatedFullscreenReturn': (check_cancel,),
    'handleCarPlayVehicleButtonRequest': (), 'viewDidLayoutSubviews': (),
    'fullscreenVideoInsets': (check_geometry,), 'updateFullscreenSurfaceGeometry': (check_geometry,),
    'restoreInlineVideoSurface': (check_corners, check_return),
    'addFullscreenExitButton': (check_oem_exit,), 'refreshFullscreenExitButton': (check_oem_exit,),
}
REMOVED = {'setFullscreenTransitionGeometry','expandFullscreenSurface','animateFullscreenEntry',
           'finishFullscreenEntry','animateFullscreenReturn','prepareCoordinatedFullscreenReturn',
           'cancelCoordinatedFullscreenReturn', 'addFullscreenExitButton', 'refreshFullscreenExitButton'}


def historical_controller():
    """Compatibility name: return current source; no historic patch replay."""
    return (ROOT / SOURCE).read_text()


def reverse_exact(test, body, replacements, expected):
    for newer, older in replacements:
        test.assertEqual(body.count(newer), 1, newer)
        body = body.replace(newer, older, 1)
    test.assertEqual(hashlib.sha256(body.encode()).hexdigest(), expected)


def check_reviewed_method(test, name, text, extract, expected=None):
    """Validate the current replacement contract; historical byte replay is retired."""
    test.assertEqual(text, (ROOT / SOURCE).read_text())
    if name in REMOVED:
        test.assertNotRegex(text, r'\bfunc\s+' + re.escape(name) + r'\s*\(')
        return
    body = extract(text, name)
    test.assertTrue(body.strip(), 'Current replacement method is empty: ' + name)
    for check in MIGRATIONS.get(name, ()):
        check(test, text, extract)
