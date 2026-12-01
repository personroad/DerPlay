"""R314 exact successor; historical digests remain unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = '8d8298a46946532c764150292895f0787c6ce53d26cd0b39a34190d603dcc11e'
SCOPE = frozenset(('Sources/TDSCarKitCore/AnnexB.swift', 'Tools/derplay/r313_successor.py'))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r314(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
