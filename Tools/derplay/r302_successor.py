"""R302 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '1d621ed1ba930b75feecc3ca781610957705179502b2fd9f9daff85cb27680f2'
SCOPE = frozenset(('App/CarLifeOutput.swift', 'Tools/derplay/r289_successor.py', 'Tools/derplay/r299_successor.py', 'Tools/derplay/test_frozen_baseline.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
