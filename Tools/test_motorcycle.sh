#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-motorcycle.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT
swiftc -swift-version 5 "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift" \
  "$project_root/Sources/DerPlayProtocolCore/Localization.swift" \
  "$project_root/App/TailingSocket.swift" "$project_root/App/TailingProtocol.swift" "$project_root/App/TailingDisplayProfile.swift" "$project_root/App/Zeeho62MediaSize.swift" "$project_root/Sources/DerPlayProtocolCore/Binary.swift" \
  "$project_root/App/Protocols/EasyConn/EasyConnDiscovery.swift" \
  "$project_root/App/EryaProtocol.swift" "$project_root/App/EryaConnection.swift" \
  "$project_root/App/YunmoProtocol.swift" "$project_root/App/YunmoConnection.swift" \
  "$project_root/App/ThinkerRideProtocol.swift" "$project_root/App/ThinkerRideConnection.swift" "$project_root/App/VehicleProfiles/MotorcycleProfile.swift" "$project_root/App/VehicleProfiles/EasyConnVehicleProfiles.swift" \
  "$project_root/Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/DerPlayVehicleProfileCatalog.swift" \
  "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift" \
  "$project_root/Tools/MotorcycleProtocolSmoke.swift" -o "$work_dir/motorcycle-test"
"$work_dir/motorcycle-test"
