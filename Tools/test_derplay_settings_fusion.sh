#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -warnings-as-errors "$root/Sources/TDSCarKitCore/Localization.swift" "$root/App/CarPlayControls.swift" "$root/App/DerPlay/Adapters/DerPlaySettingsComposer.swift" "$root/App/DerPlay/Adapters/DerPlayAudioCapability.swift" "$root/App/DerPlay/Adapters/DerPlayGeometryAdapter.swift" "$root/App/DisplayViewArea.swift" "$root/App/DerPlay/Models/ModeRegionGeometry.swift" "$root/App/DerPlay/Models/CarPlayDisplayGeometry.swift" "$root/App/DerPlay/Models/CarPlayGeometrySession.swift" "$root/App/DerPlay/Models/CarPlayGeometryEditor.swift" "$root/App/DerPlay/Models/CarPlayPanePlacement.swift" "$root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift" "$root/App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift" "$root/App/DerPlay/Views/CarPlayPaneLayoutEditor.swift" "$root/Tools/DerPlaySettingsFusionSmoke.swift" -o "$tmp/fusion"
"$tmp/fusion"

python3 "$root/Tools/test_derplay_easyconn_generic.py"

python3 "$root/Tools/test_derplay_build_version.py"
