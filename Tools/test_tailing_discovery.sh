#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
sources=("$root/App/TailingDiscovery.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DeviceDiscovery.swift" "$root/Tools/TailingDiscoverySmoke.swift")
if [[ "$(uname -s)" == Darwin ]]; then
    sources+=("$root/Sources/TDSCarKitCore/Localization.swift" "$root/App/TailingSocket.swift" "$root/App/TailingDisplayProfile.swift" "$root/App/TailingProtocol.swift")
else
    echo 'Linux: real candidate adapter and Core policy only; Darwin interface/socket paths are not compiled or exercised.'
fi
"${SWIFTC:-swiftc}" -swift-version 5 "${sources[@]}" -o "$stage/discovery-test"
"$stage/discovery-test"
