"""R316 exact successor; earlier source locks remain byte-for-byte unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '80a66b6ad6345abc49682fa66ef566bbf89450afd83882a9b503263c4afe7a85'
SCOPE = frozenset(('App/H264Surface.swift', 'App/NativeReceiver.swift', 'App/ReceiverViewController.swift', 'Tools/derplay/r315_successor.py', 'Tools/derplay/test_r313_successor.py', 'Tools/derplay/test_r315_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r316(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
