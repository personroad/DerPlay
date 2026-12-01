"""R305 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '8a184643bd21cea85b2ba8b24615f00d0ce07f6f8ff63475e1142e9d90d33ff4'
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r304_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
