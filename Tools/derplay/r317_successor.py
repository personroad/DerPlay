"""R317 exact successor; earlier source locks remain byte-for-byte unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '8d986ce42572371b2eb482700383661355c8c5c2256d6c3fd8db370931468a0f'
SCOPE = frozenset(('App/H264Surface.swift', 'App/NativeReceiver.swift', 'App/ReceiverViewController.swift', 'Tools/derplay/r316_successor.py', 'Tools/derplay/test_r312_successor.py', 'Tools/derplay/test_r316_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r317(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
