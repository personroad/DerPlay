# Build142 — CarWithin control enum forward compatibility

## Change

`ProjectionControlCommand` is a public, non-frozen enum from the separately compiled `DerPlayIntegrationContracts` module. `CarWithinControlSession.sendControl(_:)` now has an `@unknown default` branch that returns without emitting a HID report or invoking Siri. Every known command case and its existing HID mapping remain unchanged.

## Why

Apple CI #50048384670 reported that the switch covered known cases but the imported enum could gain additional cases in a future SDK revision. An unknown future case must not be guessed as an existing vehicle key. Ignoring it is the safe forward-compatible behavior.

## Evidence and limits

- Source regression: `Tools/test_projection_control_unknown_case.py` verifies the unknown branch returns and contains no HID/Siri dispatch.
- The source change updates the CarWithin provider byte lock, active revision metadata, and the exact SourceMap/IntegrationLedger target hashes.
- New Apple compilation is required to confirm the warning is gone on the supported Xcode toolchain.
- This is a defensive adapter change; it does not change the SDK enum, wire format, or known command behavior.
