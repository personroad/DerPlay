"""R252 candidate integrity overlay; not a device or release acceptance result."""
import hashlib, json
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
LOCK = json.loads((ROOT / 'DerPlay/R252-candidate-lock.json').read_text())
FILES = frozenset(['App/BrowserReceiverPage.swift', 'App/CarPlayVehicleButtonPolicy.swift', 'App/CarPlayAudio.swift', 'App/CarPlayMediaSession.swift', 'App/DerPlayGlassUI.swift', 'App/Localization/Localizable.xcstrings', 'App/Localization/Receiver.en.html', 'App/NativeReceiver.swift', 'App/ReceiverConfiguration.swift', 'App/ReceiverViewController.swift', 'App/SettingsUI.swift', 'App/VideoOutputServer.swift', 'App/WiFiPresetStore.swift'])
METHODS = frozenset(['appearanceChanged', 'commitStartupSettings', 'configureDisplay', 'configureSettingsControls', 'derPlayIdentityPage', 'loadIdentity', 'hideFullscreen', 'stop', 'toggleReceiver', 'updatePictureInPicturePolicy', 'restartCarPlay', 'planDisplay', 'showFullscreen', 'browserHistoricalRatio', 'viewWillTransition', 'setFullscreenTransitionGeometry', 'expandFullscreenSurface', 'animateFullscreenEntry', 'finishFullscreenEntry', 'addFullscreenExitButton', 'refreshFullscreenExitButton', 'exitFullscreenAnimated', 'animateFullscreenReturn', 'captureLocalDisplayEvidence', 'updateVideoAspect', 'prepareCoordinatedFullscreenReturn', 'cancelCoordinatedFullscreenReturn', 'handleCarPlayVehicleButtonRequest'])

def digest(data):
    return hashlib.sha256(data).hexdigest()

def check_file(test, name, expected_current_digest=None):
    from r253_candidate_lock import CURRENT_SOURCE_MANIFEST
    if name not in CURRENT_SOURCE_MANIFEST:
        test.fail('File is outside the current source inventory: ' + name)
    if expected_current_digest is not None:
        test.assertEqual(expected_current_digest, CURRENT_SOURCE_MANIFEST[name], name + ' expected current digest')
    path = ROOT / name
    test.assertTrue(path.is_file(), 'Missing current source: ' + name)
    test.assertEqual(digest(path.read_bytes()), CURRENT_SOURCE_MANIFEST[name], name)


def check_method(test, name, controller, extract):
    from r253_candidate_lock import check_method as check_current_method
    check_current_method(test, name, controller, extract)
