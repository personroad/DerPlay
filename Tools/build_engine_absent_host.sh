#!/bin/bash
# Same product/scene; omit the complete local provider source unit. Shared
# protocol/transport libraries and platform audio remain intentionally linked.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
derived="${DERPLAY_ENGINE_ABSENT_DERIVED_DATA:-$(mktemp -d)}"
excluded="$(python3 "$root/Tools/carwithin_source_unit.py" --excluded-names)"
xcodebuild -project "$root/TDSCarKit.xcodeproj" -scheme TDSCarKit -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG DERPLAY_EXCLUDE_LOCAL_ENGINE $(CARLINK_DIRECT_SWIFT_FLAGS)' \
  "EXCLUDED_SOURCE_FILE_NAMES=$excluded" build
printf 'Engine-absent acceptance build: %s\n' "$derived/Build/Products/Debug-iphonesimulator/TDSCarKit.app"
