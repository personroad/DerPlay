#!/bin/bash
# Acceptance configuration only: same product/scene, omit local control engine,
# concrete control session and native CarPlay media session from Swift compilation.
# Shared protocol primitives, audio cleanup, and transport package still serve
# the product; this is NOT yet evidence of a completely independent binary.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
derived="${DERPLAY_ENGINE_ABSENT_DERIVED_DATA:-$(mktemp -d)}"
xcodebuild -project "$root/TDSCarKit.xcodeproj" -scheme TDSCarKit -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG DERPLAY_EXCLUDE_LOCAL_ENGINE $(CARLINK_DIRECT_SWIFT_FLAGS)' \
  'EXCLUDED_SOURCE_FILE_NAMES=CarWithinEngine.swift CarWithinControlSession.swift CarPlayMediaSession.swift' build
printf 'Engine-absent acceptance build: %s\n' "$derived/Build/Products/Debug-iphonesimulator/TDSCarKit.app"
