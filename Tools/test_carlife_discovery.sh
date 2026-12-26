#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d /private/tmp/carwithin-carlife.XXXXXX)"
trap 'rm -rf "$work_dir"' EXIT
{
  printf 'import Foundation\nimport AVFoundation\n'
  sed -n '/^struct VehiclePCM16 {/,/^}/p' "$project_root/App/Protocols/CarLink/CarLinkDirect.swift"
  sed -n '/^enum BrowserPCM16 {/,/^}/p' "$project_root/App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift"
} > "$work_dir/VehiclePCM16.swift"
xcrun swiftc -parse-as-library -swift-version 5 \
  "$project_root"/Sources/DerPlayProtocolCore/{Binary,VideoCodec,AnnexB,Localization}.swift \
  "$project_root/App/Protocols/CarPlay/Input/CarPlayControls.swift" "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionInputContracts.swift" "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift" "$project_root/App/Protocols/CarLife/CarLifeOutput.swift" "$project_root/App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift" \
  "$work_dir/VehiclePCM16.swift" "$project_root/Tools/CarLifeDiscoverySmoke.swift" -o "$work_dir/discovery-test"
"$work_dir/discovery-test" "$@"
