#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d /private/tmp/carwithin-tailing.XXXXXX)"
trap 'rm -rf "$work_dir"' EXIT
swiftc -swift-version 5 "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift" "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/PxcSessionPolicies.swift" -D TAILING_MEDIA_SMOKE \
  "$project_root"/Sources/DerPlayProtocolCore/{Binary,VideoCodec,AnnexB,Localization}.swift \
  "$project_root"/App/Tailing*.swift "$project_root/App/ZeehoDiscovery.swift" "$project_root/Sources/DerPlayProtocolCore/ZeehoCapabilities.swift" "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/DeviceDiscovery.swift" "$project_root/App/Zeeho62MediaSize.swift" "$project_root/App/ZeehoInput.swift" "$project_root/App/Protocols/CarPlay/Input/CarPlayControls.swift" "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionInputContracts.swift" "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift" "$project_root/App/Protocols/EasyConn/PxcConnection.swift" "$project_root/App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift" "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift" "$project_root/App/Protocols/EasyConn/PxcAutoStartProbe.swift" "$project_root/Tools/PxcAutoStartProbeSmoke.swift" "$project_root/App/Protocols/EasyConn/EasyConnDiscovery.swift" "$project_root/Tools/CfmotoNegotiationSmoke.swift" \
  "$project_root/Tools/TailingProtocolSmoke.swift" "$project_root/Tools/TailingMediaSmoke.swift" \
  -o "$work_dir/tailing-test"
"$work_dir/tailing-test"
