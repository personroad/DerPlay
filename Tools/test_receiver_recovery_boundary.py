#!/usr/bin/env python3
"""Guard the extracted DerPlay instrument recovery policy boundary."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
receiver = (ROOT / "App/NativeReceiver.swift").read_text()
policy = (ROOT / "Modules/DerPlayReceiverSupport/Sources/DerPlayReceiverSupport/InstrumentRecoveryPolicy.swift").read_text()

assert "typealias ReconnectingInstrument = DerPlayReceiverSupport.ReconnectingInstrument" in receiver
assert "private var instrumentReconnectProbe: InstrumentRecoveryProbe?" in receiver
assert "InstrumentRecoveryPolicy.shouldReportStale(" in receiver
assert "InstrumentRecoveryPolicy.staleVideoDelay" in receiver
assert "self.instrumentReconnectProbe = probe" in receiver
assert "instrumentReconnectProbe = nil" in receiver
assert "private enum ReconnectingInstrument" not in receiver
assert "public enum InstrumentRecoveryPolicy" in policy
assert "currentGeneration == probe.receiverGeneration" in policy
assert "currentAddress == probe.address" in policy
assert "(lastInstrumentVideoAt ?? 0) < probe.reconnectStartedAt" in policy
print("PASS: NativeReceiver delegates stale-video recovery decisions to DerPlayReceiverSupport")
