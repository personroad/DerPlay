"""R319 exact successor; earlier source locks remain byte-for-byte unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '1d3975a61aee79f2f72340b25fa3766f3eadfa783a61de5133993ebc90f40d21'
SCOPE = frozenset(('App/H264Surface.swift', 'App/NativeReceiver.swift', 'App/ReceiverViewController.swift', 'Tools/derplay/r318_successor.py', 'Tools/derplay/test_r318_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
