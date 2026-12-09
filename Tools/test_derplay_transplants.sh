#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 "$root/App/CarPlayVehicleButtonPolicy.swift" "$root/Tools/CarPlayVehicleButtonSmoke.swift" -o "$tmp/oem"
"$tmp/oem"
bash "$root/Tools/test_derplay_m2.sh"
