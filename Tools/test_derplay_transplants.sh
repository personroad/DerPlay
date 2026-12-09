#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 "$root/App/CarPlayVehicleButtonPolicy.swift" "$root/Tools/CarPlayVehicleButtonSmoke.swift" -o "$tmp/oem"
"$tmp/oem"
bash "$root/Tools/test_derplay_m2.sh"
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
