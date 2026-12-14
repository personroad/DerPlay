#!/usr/bin/env python3
"""Guard the shared receiver's local-network and listener diagnostic contract."""
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
assert info.get("NSLocalNetworkUsageDescription", "").strip()
declared = {str(v).rstrip(".").casefold() for v in info.get("NSBonjourServices", [])}
receiver = (ROOT / "App/NativeReceiver.swift").read_text(encoding="utf-8")
used = set()
for source in (ROOT / "App").rglob("*.swift"):
    text = source.read_text(encoding="utf-8")
    used.update(m.group(1).rstrip(".").casefold() for m in re.finditer(r'["\'](_[A-Za-z0-9-]+\._(?:tcp|udp))\.?["\']', text))
missing = sorted(used - declared)
assert not missing, f"Bonjour declarations missing: {missing}"
assert "case .failed(let error)" in receiver, "listener must retain the underlying NWError"
assert "NoAuth" in receiver, "NoAuth needs a dedicated diagnostic"
assert "candidate.cancel()" in receiver, "listener fallback must cancel the old listener"
assert "self.stopOnQueue()" in receiver, "new receiver generations must stop old resources first"
print("PASS: local-network usage and Bonjour service declarations")
print("PASS: listener failure and NoAuth diagnostics")
print("PASS: old listener cancellation and receiver-generation cleanup guard")
