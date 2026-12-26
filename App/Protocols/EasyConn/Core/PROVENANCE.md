# OpenCfMoto protocol engine

Source: Kevinparra535/opencfmoto-ios, Git tree 43d063e29fa8df249174722e31d6a5831df8c1a5.
License: AGPL-3.0-or-later; original SPDX identifiers, LICENSE, NOTICE and CREDITS retained.

This is the vendored OpenCfMotoCore package. In the DerPlay 0.0.1 Build50 candidate it is
used as DerPlay's shared generic PXC session engine for the generic PXC, automatic-profile and
explicit Legacy presets, and for the existing 552X Legacy presets. The iOS Bonjour adapter in
`App/OpenCfMotoDashDiscovery.swift` is adapted from the upstream `OpenCfMotoApple/BonjourDashDiscovery.swift`.
`App/OpenCfMotoPxcBridge.swift` binds the core to DerPlay's selected Wi-Fi address, same-subnet
peer policy, CarWithin frame queue and normalized CarPlay touch callback.

CarWithin's model-specific instrument profiles and non-PXC transports remain separate. The Ford
plain-text and Headlink automotive adapters are not routed through this PXC engine. This keeps
vehicle-specific port, wake-up, identity and media exceptions out of the generic OpenCfMoto path.
At Build50 the upstream core sources were not rewritten; integration changes lived in DerPlay's adapter layer. Later local source changes are recorded below and in Git.

The package supports iOS 15/macOS 13; the host application's deployment target is unchanged.

Build65 selected import: five package paths changed in the supplied CarWithin snapshot
`75d6b348406041adefd43aeea2d4b73543571dc9` were imported byte-for-byte, preserving
the original optional canvas override and its nil default. The origin tree above remains
the base provenance, not an assertion that all active bytes are unchanged from it.
See `docs/architecture/UPSTREAM-OPENCFMOTO-75D6B348-PORT.md` in the composed source root.

Build196 Recovery35 local integration delta: `LinkOptions.reconnectOnMissingStreamingFrames` defaults to upstream behavior; `LinkSession.watchdogLoop` gates only the streaming-no-frame forced reconnect with it. The generic DerPlay CarPlay relay opts out, named dashboard profiles do not. First-frame recovery, heartbeat, closed-socket recovery and wire protocol remain unchanged. This is a DerPlay patch to the vendored source, not an upstream revision or an official protocol requirement.

Build001: moved the previously compiled transport subset into the DerPlay local EasyConn module. Files explicitly excluded by the former package were archived outside the product source tree. Original licensing and protocol behavior are retained. No claim of an independent clean-room protocol rewrite.
