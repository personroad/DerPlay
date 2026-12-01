"""R309 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = 'd2c52fc46504c76f0920d761b0b14daf94c7bb617c693c5c2c4ab237446441a5'
SCOPE = frozenset(('App/DerPlayProtocolPreferences.swift', 'App/ReceiverViewController.swift', 'Tools/derplay/r253_candidate_lock.py', 'Tools/derplay/r299_method_migration.py', 'Tools/derplay/r308_successor.py', 'Tools/derplay/test_feature_integrity.py', 'Tools/derplay/test_glass_ui.py', 'Tools/derplay/test_r251_settings.py', 'Tools/derplay/test_r308_successor.py', 'Tools/derplay/test_screen_profiles.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
