"""R320 exact successor; reverses only this round before older lineage checks."""
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path
from current_source_integrity import verify_bytes

ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "30fd90016de9430cbc18de6a1125a7f52f22ade51d1fa4a2a24b88d14d47fd61"
SCOPE = frozenset((
    "App/ReceiverViewController.swift",
    "PROJECT_REQUIREMENTS.md",
    "docs/DERPLAY_TASKS.md",
    "Tools/derplay/r319_successor.py",
    "Tools/derplay/r299_method_migration.py",
    "Tools/derplay/r254_candidate_lock.py",
    "Tools/derplay/r255_candidate_lock.py",
    "Tools/derplay/test_r241_local_geometry.py",
    "Tools/derplay/run_local_geometry_smoke.py",
    "Tools/derplay/LocalPhoneGeometrySmoke.swift",
))


def digest(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def require(ok: bool, message: str) -> None:
    if not ok:
        raise AssertionError(message)


def recover_current(name: str, raw: bytes) -> bytes:
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
def recover_r320(name: str, raw: bytes) -> bytes:
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
