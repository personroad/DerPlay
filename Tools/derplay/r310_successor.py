"""R310 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = 'a578949d3cae3418df74e03ccc030d18fd033cd47f20a0e531157ebc16af7ac6'
SCOPE = frozenset(('App/H264Surface.swift', 'Tools/derplay/r253_candidate_lock.py', 'Tools/derplay/r309_successor.py', 'Tools/derplay/test_frozen_baseline.py', 'Tools/derplay/test_r253_fullscreen_geometry.py', 'Tools/derplay/test_r302_successor.py', 'Tools/derplay/test_r309_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r310(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
