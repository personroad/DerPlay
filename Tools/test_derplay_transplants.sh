#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 "$root/App/CarPlayVehicleButtonPolicy.swift" "$root/Tools/CarPlayVehicleButtonSmoke.swift" -o "$tmp/oem"
"$tmp/oem"
# Retired layout fixture is optional, not a product acceptance gate.
swiftc -swift-version 5 -warnings-as-errors "$root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayGeometry.swift" \
  "$root/Tools/DerPlayOriginalDisplayGeometrySmoke.swift" -o "$tmp/original-display"
"$tmp/original-display"
# Verify the actual active shell projections and declarations before Apple build.
swiftc -swift-version 5 -warnings-as-errors \
  "$root/App/DerPlay/ViewModels/DerPlayHomeViewModel.swift" \
  "$root/Tools/DerPlayHomePresentationSmoke.swift" -o "$tmp/home"
"$tmp/home"
swiftc -swift-version 5 -warnings-as-errors \
  "$root/App/DerPlay/ViewModels/DerPlayVehiclePresentation.swift" \
  "$root/Tools/DerPlayVehiclePresentationSmoke.swift" -o "$tmp/vehicle"
"$tmp/vehicle"
bash "$root/Tools/test_derplay_dock.sh"
# R518 opt-in structural report: no message payloads or identifiers in output.
swiftc -swift-version 5 -warnings-as-errors "$root/App/DerPlay/Models/CarPlayMediaEvidence.swift" \
  "$root/Sources/DerPlayProtocolCore/IAP2.swift" "$root/Sources/DerPlayProtocolCore/Binary.swift" \
  "$root/Sources/DerPlayProtocolCore/Localization.swift" "$root/Tools/DerPlayMediaEvidenceSmoke.swift" -o "$tmp/evidence"
"$tmp/evidence"
# Actual Foundation-only artwork state machine with synthetic iAP2 fixtures.
swiftc -swift-version 5 -warnings-as-errors "$root/Sources/DerPlayProtocolCore/IAP2.swift" \
  "$root/Sources/DerPlayProtocolCore/AccessoryMessages.swift" "$root/Sources/DerPlayProtocolCore/Binary.swift" \
  "$root/Sources/DerPlayProtocolCore/Localization.swift" "$root/Tools/CarPlayArtworkSmoke.swift" -o "$tmp/artwork"
"$tmp/artwork"
