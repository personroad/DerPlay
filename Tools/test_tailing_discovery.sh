#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
sources=("$root/App/TailingDiscovery.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/DeviceDiscovery.swift" "$root/Tools/TailingDiscoverySmoke.swift" "$root/Sources/DerPlayProtocolCore/ZeehoCapabilities.swift")
if [[ "$(uname -s)" == Darwin ]]; then
    sources+=("$root/App/ZeehoDiscovery.swift" "$root/Sources/DerPlayProtocolCore/Binary.swift" "$root/Sources/DerPlayProtocolCore/Localization.swift" "$root/App/TailingSocket.swift" "$root/App/TailingDisplayProfile.swift" "$root/App/TailingProtocol.swift")
else
    # Compile the original platform-neutral record, not a replacement model.
    sed '/^\/\/\/ 只在需要时启动的 Bonjour 浏览器/,$d' "$root/App/ZeehoDiscovery.swift" > "$stage/ZeehoDiscoveryRecord.swift"
    sources+=("$stage/ZeehoDiscoveryRecord.swift")
    echo 'Linux: real candidate/advertisement matching and capability record; Darwin Bonjour/interface/socket paths not exercised.'
fi
"${SWIFTC:-swiftc}" -swift-version 5 "${sources[@]}" -o "$stage/discovery-test"
"$stage/discovery-test"
