"""R294 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "a2eb868127d2881c59bdcf18d3b36811e4eacf8cfc21149534cdcab6eed297a5"
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r293_successor.py', 'Tools/derplay/test_r242_history_transition.py', 'Tools/derplay/test_r250_corner_transition.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
