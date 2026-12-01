"""R308 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '74c99f3ac24723fab105526318a8d596b633f0a31ac3cd07cfdfc3b46df69557'
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r299_method_migration.py', 'Tools/derplay/r307_successor.py', 'Tools/derplay/test_dashboard.py', 'Tools/derplay/test_r242_history_transition.py', 'Tools/derplay/test_r252_vehicle_button.py', 'Tools/derplay/test_r253_fullscreen_geometry.py', 'Tools/derplay/test_r307_successor.py', 'Tools/derplay/test_r81_glass_buttons.py', 'Tools/derplay/test_r84_button_material.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
