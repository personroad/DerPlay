#!/usr/bin/env python3
"""Guard the extracted DerPlay instrument recovery policy boundary."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
policy = (ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/InstrumentRecoveryPolicy.swift").read_text()

assert "typealias ReconnectingInstrument = DerPlayCore.ReconnectingInstrument" in receiver
assert "private var instrumentRecovery = InstrumentRecoveryState()" in receiver
assert "self.instrumentRecovery.reportStale(" in receiver
assert "InstrumentRecoveryPolicy.shouldReportStale(" in policy
assert "InstrumentRecoveryPolicy.staleVideoDelay" in receiver
assert "self.instrumentRecovery.begin(" in receiver
assert "instrumentRecovery.reset()" in receiver
assert "private enum ReconnectingInstrument" not in receiver
assert "public enum InstrumentRecoveryPolicy" in policy
assert "currentGeneration == probe.receiverGeneration" in policy
assert "currentAddress == probe.address" in policy
assert "(lastInstrumentVideoAt ?? 0) < probe.reconnectStartedAt" in policy
print("PASS: NativeReceiver delegates stale-video recovery decisions to DerPlayCore")

assert "owner.instrumentRecovery.observeVideo(" in receiver
assert "private var instrumentReconnectProbe" not in receiver
assert "private var lastInstrumentVideoAt" not in receiver

host_ui = (ROOT / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
assert "public var displayName: String" in policy
assert "instrument.displayName" in host_ui
assert "recoveringInstrument.displayName" in host_ui
assert "instrument.name" not in host_ui
assert "recoveringInstrument.name" not in host_ui
print("PASS: recovery UI uses the Core ReconnectingInstrument displayName contract")
