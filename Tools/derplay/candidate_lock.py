"""Unified historical candidate-lock helpers backed by the current source inventory.

Historical lock JSON remains available as test evidence. This module centralizes
all shared behavior so each revision no longer needs a duplicate Python wrapper.
"""
import hashlib
import json
import re
from pathlib import Path
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[2]
CURRENT_SOURCE_MANIFEST = json.loads(
    (ROOT / "DerPlay/R337-current-source.json").read_text(encoding="utf-8")
)
RETIRED_METHODS = frozenset((
    "setFullscreenTransitionGeometry", "expandFullscreenSurface", "animateFullscreenEntry",
    "finishFullscreenEntry", "addFullscreenExitButton", "refreshFullscreenExitButton",
    "animateFullscreenReturn", "prepareCoordinatedFullscreenReturn",
    "cancelCoordinatedFullscreenReturn", "allowsNativeZoomDismissal",
))
PRIVATE_HANDOVER_PATHS = frozenset((
    "Tools/derplay/create_r257_handover_package.py",
    "Tools/derplay/test_r257_handover_package.py",
    "R257-START-HERE.md", "docs/R257-development-report.md",
    "docs/R257-task-progress.md", "docs/R257-MASTER-HANDOVER.md",
    "docs/DERPLAY_TASKS.md", "docs/DERPLAY_MASTER_HANDOVER.md",
    "Tools/derplay/r253_candidate_lock.py",
    "Tools/derplay/r254_candidate_lock.py",
    "Tools/derplay/r255_candidate_lock.py",
    "Tools/derplay/r256_candidate_lock.py",
    "Tools/derplay/r257_candidate_lock.py",
))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def _load_lock(root, revision):
    path = Path(root) / "DerPlay" / f"{revision}-candidate-lock.json"
    return json.loads(path.read_text(encoding="utf-8"))


def _check_current_inventory(test, root, manifest):
    from current_source_integrity import verify
    test.assertEqual(verify(Path(root), manifest), [])


def _check_file(test, name, expected_current_digest, root, manifest):
    if name not in manifest:
        test.fail("File is outside the current source inventory: " + name)
    if expected_current_digest is not None:
        test.assertEqual(
            expected_current_digest, manifest[name],
            name + " expected current digest"
        )
    path = Path(root) / name
    test.assertTrue(path.is_file(), "Missing current source: " + name)
    test.assertEqual(digest(path.read_bytes()), manifest[name], name)


def _check_method(test, name, controller, extract, root, lock):
    entry = lock.get("methods", {}).get(name, {})
    if name in RETIRED_METHODS or entry.get("candidate_sha256") is None:
        test.assertNotRegex(controller, r"\bfunc\s+" + re.escape(name) + r"\s*\(")
        return
    canonical = (Path(root) / "App/ReceiverViewController.swift").read_text(encoding="utf-8")
    try:
        from current_ui_method import method as canonical_method
        expected = canonical_method(canonical, name)
        actual = extract(controller, name)
    except (ValueError, IndexError, AssertionError) as error:
        test.fail("Unable to extract current method " + name + ": " + str(error))
    test.assertTrue(expected.strip(), "Current method is empty: " + name)
    test.assertEqual(actual, expected, "Method differs from current checked-in source: " + name)


def check_current_inventory(test, root=None):
    _check_current_inventory(test, ROOT if root is None else root, CURRENT_SOURCE_MANIFEST)


def check_file(test, name, expected_current_digest=None):
    _check_file(test, name, expected_current_digest, ROOT, CURRENT_SOURCE_MANIFEST)


def check_method(test, name, controller, extract):
    lock = _load_lock(ROOT, "R252")
    _check_method(test, name, controller, extract, ROOT, lock)


def for_revision(revision):
    """Return an isolated helper namespace bound to one historical lock."""
    if revision not in {"R252", "R253", "R254", "R255", "R256", "R257"}:
        raise ValueError("Unsupported candidate-lock revision: " + str(revision))
    namespace = SimpleNamespace()
    namespace.ROOT = ROOT
    namespace.revision = revision
    namespace.LOCK = _load_lock(namespace.ROOT, revision)
    namespace.FILES = frozenset(namespace.LOCK.get("files", {}))
    namespace.METHODS = frozenset(namespace.LOCK.get("methods", {}))
    namespace.CURRENT_SOURCE_MANIFEST = CURRENT_SOURCE_MANIFEST
    namespace.PRIVATE_HANDOVER_PATHS = PRIVATE_HANDOVER_PATHS
    namespace.digest = digest
    namespace.check_current_inventory = lambda test, root=None: _check_current_inventory(
        test, namespace.ROOT if root is None else root, namespace.CURRENT_SOURCE_MANIFEST
    )
    namespace.check_file = lambda test, name, expected_current_digest=None: _check_file(
        test, name, expected_current_digest, namespace.ROOT, namespace.CURRENT_SOURCE_MANIFEST
    )
    namespace.check_method = lambda test, name, controller, extract: _check_method(
        test, name, controller, extract, namespace.ROOT, namespace.LOCK
    )
    return namespace


# Default compatibility surface for the oldest still-active candidate-lock tests.
LOCK = _load_lock(ROOT, "R252")
FILES = frozenset((
    "App/BrowserReceiverPage.swift", "App/CarPlayVehicleButtonPolicy.swift",
    "App/CarPlayAudio.swift", "App/CarPlayMediaSession.swift", "App/DerPlayGlassUI.swift",
    "App/Localization/Localizable.xcstrings", "App/Localization/Receiver.en.html",
    "App/NativeReceiver.swift", "App/ReceiverConfiguration.swift",
    "App/ReceiverViewController.swift", "App/SettingsUI.swift", "App/VideoOutputServer.swift",
    "App/WiFiPresetStore.swift",
))
METHODS = frozenset((
    "appearanceChanged", "commitStartupSettings", "configureDisplay", "configureSettingsControls",
    "derPlayIdentityPage", "loadIdentity", "hideFullscreen", "stop", "toggleReceiver",
    "updatePictureInPicturePolicy", "restartCarPlay", "planDisplay", "showFullscreen",
    "browserHistoricalRatio", "viewWillTransition", "setFullscreenTransitionGeometry",
    "expandFullscreenSurface", "animateFullscreenEntry", "finishFullscreenEntry",
    "addFullscreenExitButton", "refreshFullscreenExitButton", "exitFullscreenAnimated",
    "animateFullscreenReturn", "captureLocalDisplayEvidence", "updateVideoAspect",
    "prepareCoordinatedFullscreenReturn", "cancelCoordinatedFullscreenReturn",
    "handleCarPlayVehicleButtonRequest",
))
