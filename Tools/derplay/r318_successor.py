"""R318 exact successor; earlier source locks remain byte-for-byte unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '1be93cf2b722b07c93cd2e1609a452fc4724b7b4a150190764aa495e62a5af3d'
SCOPE = frozenset(('App/NativeReceiver.swift', 'App/H264Surface.swift', 'Tools/derplay/r317_successor.py', 'Tools/derplay/test_r317_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r318(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
