#!/bin/bash
set -euo pipefail
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "test_easyconn_bridge.sh requires macOS (Darwin sockets and Security framework)." >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-easyconn-wire.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# The bridge smoke uses two distinct loopback aliases through an explicit test-only peer-policy
# override; production builds continue to reject loopback addresses.
bash "$root/Tools/test_easyconn_compatibility.sh"
swift build --package-path "$root/Vendor/OpenCfMotoKit"
bin="$(swift build --package-path "$root/Vendor/OpenCfMotoKit" --show-bin-path)"
swiftc -swift-version 5 -I "$bin/Modules" \
  "$bin"/OpenCfMotoCore.build/*.o \
  "$root/Sources/TDSCarKitCore/Localization.swift" \
  "$root/Sources/TDSCarKitCore/Binary.swift" \
  "$root/App/TailingProtocol.swift" "$root/App/TailingDisplayProfile.swift" \
  "$root/App/TailingSocket.swift" "$root/App/EasyConnHuidSigner.swift" \
  "$root/App/OpenCfMotoDashDiscovery.swift" "$root/App/OpenCfMotoPxcBridge.swift" "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift" \
  "$root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" \
  "$root/Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift" \
  "$root/Tools/EasyConnBridgeSmoke.swift" -o "$work/wire-test"
"$work/wire-test"
swiftc -swift-version 5 -I "$bin/Modules" \
  "$bin"/OpenCfMotoCore.build/*.o \
  "$root/App/OpenCfMotoDashDiscovery.swift" "$root/Tools/EasyConnCompatibilitySmoke.swift" -o "$work/compat-test"
"$work/compat-test"
