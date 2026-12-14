#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$root/Vendor/OpenCfMotoKit"
bin="$(swift build --package-path "$root/Vendor/OpenCfMotoKit" --show-bin-path)"
work="$(mktemp -d "${TMPDIR:-/tmp}/derplay-easyconn-compat.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -I "$bin/Modules" \
  "$bin"/OpenCfMotoCore.build/*.o \
  "$root/App/OpenCfMotoDashDiscovery.swift" "$root/Tools/EasyConnCompatibilitySmoke.swift" -o "$work/compat-test"
# Typecheck the real adapter and actual extracted contract/policy types, not
# a duplicate of PxcConnection.MediaSize or fake compatibility policies.
swiftc -typecheck -swift-version 5 -I "$bin/Modules" \
  "$root/Tools/EasyConnBridgeTypecheckStubs.swift" "$root/App/EasyConnHuidSigner.swift" \
  "$root/App/OpenCfMotoDashDiscovery.swift" "$root/App/OpenCfMotoPxcBridge.swift" \
  "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift" \
  "$root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" \
  "$root/Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift"
"$work/compat-test"
