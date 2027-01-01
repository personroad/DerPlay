#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$root/App/Protocols/EasyConn/Core"
bin="$(swift build --package-path "$root/App/Protocols/EasyConn/Core" --show-bin-path)"
work="$(mktemp -d "${TMPDIR:-/tmp}/derplay-easyconn-compat.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -I "$bin/Modules" \
  "$bin"/DerPlayEasyConnCore.build/*.o \
  "$root/Tools/EasyConnNetServiceSmokeStub.swift" \
  "$root/App/Protocols/EasyConn/EasyConnDiscoveryTransport.swift" "$root/Tools/EasyConnCompatibilitySmoke.swift" -o "$work/compat-test"
# Typecheck the real adapter and actual extracted contract/policy types, not
# a duplicate of PxcConnection.MediaSize or fake compatibility policies.
swiftc -typecheck -swift-version 5 -I "$bin/Modules" \
  "$root/App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift" \
  "$root/Tools/EasyConnBridgeTypecheckStubs.swift" "$root/App/Protocols/EasyConn/EasyConnHuidSigner.swift" \
  "$root/Tools/EasyConnNetServiceSmokeStub.swift" \
  "$root/App/Protocols/EasyConn/EasyConnDiscoveryTransport.swift" "$root/App/Protocols/EasyConn/EasyConnPxcBridge.swift" \
  "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift" \
  "$root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" \
  "$root/Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift"
"$work/compat-test"
