#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -warnings-as-errors \
  "$root/Sources/DerPlayProtocolCore/Localization.swift" \
  "$root/Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift" "$root/Tools/Reference/DerPlayDisplayLayout.swift" \
  "$root/Tools/Reference/DerPlayLocalLayoutProfile.swift" "$root/Tools/DerPlayM2Smoke.swift" -o "$tmp/derplay-m2"
"$tmp/derplay-m2"
