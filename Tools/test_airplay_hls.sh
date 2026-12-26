#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d /private/tmp/carwithin-hls.XXXXXX)"
trap 'rm -rf "$work_dir"' EXIT
xcrun swiftc -parse-as-library -swift-version 5 \
  "$project_root"/Sources/DerPlayProtocolCore/{Binary,VideoCodec,AnnexB,Localization}.swift \
  "$project_root/App/DerPlay/Outputs/BrowserAndAirPlay/FragmentedMP4.swift" "$project_root/Tools/AirPlayHLSSmoke.swift" -o "$work_dir/hls-test"
"$work_dir/hls-test"

python3 "$project_root/Tools/test_airplay_route_binding.py"
