#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
geometry="$root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift"
if [[ "$(uname -s)" != Darwin ]]; then
  sed '/^import CoreGraphics$/d' "$geometry" > "$tmp/FullscreenSafeAreaGeometry.swift"
  geometry="$tmp/FullscreenSafeAreaGeometry.swift"
fi
extension=so
if [[ "$(uname -s)" == Darwin ]]; then extension=dylib; fi
# Compile the real declaration code separately; the product geometry adapter
# consumes its public entry. This deliberately does not stand in for Apple engine linking.
swiftc -swift-version 5 -warnings-as-errors -emit-library -emit-module -module-name CarWithinNativeUnit \
  -emit-module-path "$tmp/CarWithinNativeUnit.swiftmodule" -o "$tmp/libCarWithinNativeUnit.$extension" \
  "$root/Sources/TDSCarKitCore/Localization.swift" "$root/App/ProjectionDisplayCompatibility.swift" \
  "$root/Engines/CarWithin/Source/CarPlayInfo.swift" "$root/Engines/CarWithin/Adapter/CarWithinInfoEntry.swift"
swiftc -swift-version 5 -warnings-as-errors -D DERPLAY_LINKED_DECLARATIONS -I "$tmp" -L "$tmp" -lCarWithinNativeUnit \
  "$root/Sources/TDSCarKitCore/Localization.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift" \
  "$geometry" "$root/App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift" \
  "$root/App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift" \
  "$root/App/DerPlayDockPosition.swift" "$root/Engines/CarWithin/Adapter/CarPlayInfoHostAdapter.swift" \
  "$root/Tools/DerPlayDockSmoke.swift" -o "$tmp/dock"
LD_LIBRARY_PATH="$tmp${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" DYLD_LIBRARY_PATH="$tmp${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" "$tmp/dock"
