#!/usr/bin/env bash
# Real Core Image / JPEG composition on native macOS; no simulator.
set -euo pipefail
# This is a real native media gate, not a portable wire test.
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcrun >/dev/null || ! xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1; then
    echo 'Apple macOS SDK required for real Ninebot media acceptance' >&2
    exit 127
fi
project_root="$(cd "$(dirname "$0")/.." && pwd)"
canvas_test_dir="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-ninebot-canvas.XXXXXX")"
trap 'rm -rf "$canvas_test_dir"' EXIT
"${SWIFTC:-swiftc}" -swift-version 5 \
    "$project_root/Sources/DerPlayProtocolCore/BMSFamily.swift" \
    "$project_root/Sources/DerPlayProtocolCore/ANTBMSProtocol.swift" \
    "$project_root/Sources/DerPlayProtocolCore/ANTBMSCardConfiguration.swift" \
    "$project_root/App/InstrumentVideoCanvas.swift" "$project_root/Tools/NinebotCanvasSmoke.swift" \
    "$project_root/Sources/DerPlayProtocolCore/Binary.swift" \
    "$project_root/Sources/DerPlayProtocolCore/VideoCodec.swift" \
    "$project_root/Sources/DerPlayProtocolCore/AnnexB.swift" \
    "$project_root/Sources/DerPlayProtocolCore/Localization.swift" \
    "$project_root/Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift" \
    "$project_root/App/NinebotH264Encoder.swift" "$project_root/App/TailingH264Decoder.swift" \
    -framework AVFoundation -framework VideoToolbox -framework CoreImage -framework CoreVideo -framework ImageIO -o "$canvas_test_dir/canvas-tests"
"$canvas_test_dir/canvas-tests"
