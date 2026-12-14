# Shared protocol stability lane

## Scope

This lane protects the existing CarWithin/iAP2/MFi/RTSP/PXC/CarLife/CarLink startup path while architecture work proceeds. It does not change runtime protocol behavior in the architecture-bootstrap candidate.

## Shared startup path

`AppDelegate / app host -> NativeReceiver.start -> NWListener -> Bonjour registration -> iAP2 accessory endpoint -> control session -> RTSP SETUP / RECORD -> media channel -> negotiated video`.

CarLife, CarLink, generic EasyConn and vehicle-specific outputs are separate output modes, but several depend on the same receiver lifecycle and local-network access. A failure before the mode-specific branch can make multiple modes fail together.

## Required evidence for a startup failure

Always capture:

1. Installed app version/build and GitHub Actions commit SHA.
2. iOS Settings > Privacy & Security > Local Network > DerPlay permission state.
3. Full startup log from `NativeReceiver.start` through the first failure.
4. Whether the listener reaches `.ready` and reports an actual port.
5. Whether iAP2 reports link connected and accessory authentication accepted.
6. Whether RTSP SETUP / RECORD occurs and whether the first H.264 access unit arrives.

## Regression checks

- Every app-owned Bonjour service used by registration or browsing is present in `NSBonjourServices`.
- `NSLocalNetworkUsageDescription` remains non-empty.
- Listener failure diagnostics preserve the underlying NWError and identify `NoAuth` separately.
- Stopping a generation cancels the listener, connections, service publication, media sockets and pending probes before a new generation binds.
- PXC concurrent close must complete before the same ports are rebound.

## Acceptance boundary

Static tests cannot prove iOS Local Network permission, MFi authentication, iAP2, real vehicle discovery, or media negotiation. These require an installed IPA and real-device logs. No protocol repair is declared complete without that evidence.
