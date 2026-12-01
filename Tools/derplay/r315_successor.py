"""R315 exact successor; earlier source locks remain byte-for-byte unchanged."""
import hashlib, json, subprocess, tempfile
from pathlib import Path
from current_source_integrity import verify_bytes
ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "00c36cd89afcadda82acbfc88ceb2259c3d9823174bd5c1b9b82daa03668b728"
SCOPE = frozenset((
    "App/NativeReceiver.swift",
    "Sources/TDSCarKitCore/AnnexB.swift",
    "Tools/derplay/candidate_lock.py",
    "Tools/derplay/r257_candidate_lock.py",
    "Tools/derplay/r314_successor.py",
    "Tools/derplay/test_r258_native_preview.py",
    "Tools/derplay/test_r312_successor.py",
    "Tools/derplay/test_r313_successor.py",
    "Tools/derplay/test_r314_successor.py",
))
def digest(raw): return hashlib.sha256(raw).hexdigest()
def require(ok, message):
    if not ok: raise AssertionError(message)
def recover_current(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r315(name, raw):
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
