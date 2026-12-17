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
transport = (ROOT / "Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift").read_text()
used = set()
for source in [*(ROOT / "App").rglob("*.swift"), *(ROOT / "Modules").glob("*/Sources/**/*.swift")]:
    text = source.read_text(encoding="utf-8")
    used.update(m.group(1).rstrip(".").casefold() for m in re.finditer(r'["\'](_[A-Za-z0-9-]+\._(?:tcp|udp))\.?["\']', text))
missing = sorted(used - declared)
assert not missing, f"Bonjour declarations missing: {missing}"
assert "case .failed(let error)" in transport, "listener must retain the underlying NWError"
assert "NoAuth" in transport, "NoAuth needs a dedicated diagnostic"
assert "candidate.cancel(); self.listener = nil" in transport, "listener fallback must cancel the old listener"
engine = (ROOT / "Engines/CarWithin/Source/CarWithinEngine.swift").read_text()
assert "provider.start(port: configuration.port)" in engine and "try self.runtime.activateSource(engine, prepareOutputs:" in receiver and "runtime.stop(cancelListener: { $0.stop() }" in receiver
assert "listener.cancel(cancelListener)" in (ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/DerPlayRuntime.swift").read_text()
assert "self.isCurrent(), self.listener === candidate" in transport
assert "self.stopOnQueue()" in receiver, "new receiver generations must stop old resources first"
print("PASS: local-network usage and Bonjour service declarations")
print("PASS: listener failure and NoAuth diagnostics")
print("PASS: old listener cancellation and receiver-generation cleanup guard")
