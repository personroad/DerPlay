#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -warnings-as-errors "$root/Sources/DerPlayProtocolCore/Localization.swift" "$root/App/Protocols/CarPlay/Input/CarPlayControls.swift" "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionInputContracts.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/StartupTouchBoundary.swift" "$root/App/DerPlay/Adapters/DerPlaySettingsComposer.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift" "$root/App/DerPlay/Adapters/DerPlayGeometryAdapter.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift" "$root/App/DerPlay/Models/ModeRegionGeometry.swift" "$root/App/DerPlay/Models/CarPlayDisplayGeometry.swift" "$root/App/DerPlay/Models/CarPlayGeometrySession.swift" "$root/App/DerPlay/Models/CarPlayGeometryEditor.swift" "$root/App/DerPlay/Models/CarPlayPanePlacement.swift" "$root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift" "$root/App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DerPlayFullscreenLifecycle.swift" "$root/App/DerPlay/Views/CarPlayPaneLayoutEditor.swift" "$root/Tools/DerPlaySettingsFusionSmoke.swift" -o "$tmp/fusion"
"$tmp/fusion"

swiftc -swift-version 5 -warnings-as-errors "$root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" "$root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift" "$root/Tools/DerPlayAutomotiveProfilesSmoke.swift" -o "$tmp/automotive-profiles"
"$tmp/automotive-profiles"

python3 "$root/Tools/test_derplay_easyconn_generic.py"
python3 "$root/Tools/test_derplay_open_cfmoto_route.py"

python3 "$root/Tools/test_derplay_build_version.py"
