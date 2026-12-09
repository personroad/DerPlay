#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -warnings-as-errors \
  "$root/Sources/TDSCarKitCore/Localization.swift" "$root/App/DisplayViewArea.swift" \
  "$root/App/DerPlayDockPosition.swift" "$root/App/CarPlayInfo.swift" \
  "$root/Tools/DerPlayDockSmoke.swift" -o "$tmp/dock"
"$tmp/dock"
