"""R313 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = 'e190f01d85d71f0383b58da8dea4b10e9f3dd244752b226c6ab76c6ffff55a7b'
SCOPE = frozenset(('App/H264Surface.swift', 'Tools/derplay/r312_successor.py', 'Tools/derplay/test_r312_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
