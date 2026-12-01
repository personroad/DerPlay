"""R322 exact successor; reverses only this round before older lineage checks."""
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path
from current_source_integrity import verify_bytes

ROOT = Path(__file__).resolve().parents[2]
MANIFEST_SHA = "03e6259a26a8b44c0f32819fcd46a7e545c70b885ed85600bb2a1e9a0794dd59"
SCOPE = frozenset(('App/ReceiverViewController.swift', 'Tools/derplay/r321_successor.py', 'Tools/derplay/test_r321_successor.py', 'Tools/derplay/r299_method_migration.py'))


def digest(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def require(ok: bool, message: str) -> None:
    if not ok:
        raise AssertionError(message)


def recover_current(name: str, raw: bytes) -> bytes:
    """Compatibility adapter: validate current bytes; historical replay is retired."""
    return verify_bytes(ROOT, name, raw)
