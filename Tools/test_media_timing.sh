#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/cw-timing.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library Sources/TDSCarKitCore/{Binary,Localization}.swift \
    Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/MediaSockets.swift Tools/MediaTimingSmoke.swift -o "$work/test"
"$work/test"
