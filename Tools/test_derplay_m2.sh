#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -warnings-as-errors \
  "$root/Sources/TDSCarKitCore/Localization.swift" \
  "$root/App/DisplayViewArea.swift" "$root/App/DerPlayDisplayLayout.swift" \
  "$root/App/DerPlayLocalLayoutProfile.swift" "$root/Tools/DerPlayM2Smoke.swift" -o "$tmp/derplay-m2"
"$tmp/derplay-m2"
