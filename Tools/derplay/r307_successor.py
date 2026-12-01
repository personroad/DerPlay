"""R307 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = 'd57d215c13386025b4f32e75a27651b499aba055593861da313698901ab17f05'
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r306_successor.py', 'Tools/derplay/test_r295_successor.py', 'Tools/derplay/test_r306_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
