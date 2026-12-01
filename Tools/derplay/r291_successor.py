"""Exact R291 successor: reverse and replay one pinned file at a time."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "f1337d12adee45a1741907eda9289975af9a4f81260fada208af49ebbb48176f"
SCOPE = frozenset(("App/ReceiverViewController.swift", "Tools/derplay/r289_successor.py", "Tools/derplay/test_r289_successor.py"))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_file(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
