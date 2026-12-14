#!/usr/bin/env python3
"""Ensure every app-owned Bonjour service is declared for iOS local-network privacy."""
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
assert info.get("NSLocalNetworkUsageDescription", "").strip(), "missing NSLocalNetworkUsageDescription"
declared = {str(item).rstrip(".").casefold() for item in info.get("NSBonjourServices", [])}
assert declared, "missing NSBonjourServices"

# Service types explicitly registered or browsed by the app. Search app sources,
# not test fixtures, so this catches future runtime additions as well.
used = set()
for source in [*(ROOT / "App").rglob("*.swift"), *(ROOT / "Modules").glob("*/Sources/**/*.swift")]:
    text = source.read_text(encoding="utf-8")
    used.update(m.group(1).rstrip(".").casefold() for m in re.finditer(r'["\'](_[A-Za-z0-9-]+\._(?:tcp|udp))\.?["\']', text))
missing = sorted(used - declared)
assert not missing, f"Bonjour service types missing from NSBonjourServices: {missing}"
assert "_airplay._tcp" in declared, "incoming CarPlay accessory's NWListener advertises _airplay._tcp"
assert "_tds-carkit._tcp" in declared, "CarPlay discovery service must remain declared"
print("PASS: NSLocalNetworkUsageDescription present; every app Bonjour service is declared: " + ", ".join(sorted(used)))
