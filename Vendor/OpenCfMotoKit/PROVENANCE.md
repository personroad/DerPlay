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
The upstream core sources are not rewritten; integration changes live in DerPlay's adapter layer.

The package supports iOS 15/macOS 13; the host application's deployment target is unchanged.
