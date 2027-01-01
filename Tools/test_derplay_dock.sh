#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
geometry="$root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift"
if [[ "$(uname -s)" != Darwin ]]; then
  sed '/^import CoreGraphics$/d' "$geometry" > "$tmp/FullscreenSafeAreaGeometry.swift"
  geometry="$tmp/FullscreenSafeAreaGeometry.swift"
fi
# Compile actual declaration and host mapping in the same module as production.
swiftc -swift-version 5 -warnings-as-errors \
  "$root/Sources/DerPlayProtocolCore/Localization.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift" \
  "$geometry" "$root/App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift" \
  "$root/App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift" \
  "$root/App/DerPlayDockPosition.swift" "$root/App/ProjectionDisplayCompatibility.swift" \
  "$root/App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift" "$root/App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift" \
  "$root/Tools/DerPlayDockSmoke.swift" -o "$tmp/dock"
"$tmp/dock" "$root"
