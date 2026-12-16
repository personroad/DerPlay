#!/bin/bash
# Compile/typecheck the actual provider source without NativeReceiver,
# ReceiverConfiguration, AppHost, BMS, vehicle outputs, or UI. Shared native
# primitives and host-neutral ports are the same files used by the application.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
command -v xcrun >/dev/null || { echo 'Apple SDK/xcrun required for real provider typecheck' >&2; exit 127; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
for name in DerPlayIntegrationContracts DerPlayCarWithinTransport; do
  swift build --package-path "Modules/$name" --scratch-path "$work/$name"
done
sdk="$(swift build --package-path Modules/DerPlayIntegrationContracts --scratch-path "$work/DerPlayIntegrationContracts" --show-bin-path)"
transport="$(swift build --package-path Modules/DerPlayCarWithinTransport --scratch-path "$work/DerPlayCarWithinTransport" --show-bin-path)"
files=()
implementation_files="$(python3 Tools/carwithin_source_unit.py --implementation-files)"
while IFS= read -r file; do files+=("$file"); done <<< "$implementation_files"
# Include the original shared protocol library directly, as the App target does,
# avoiding a second copy of its types in the production executable.
xcrun --sdk macosx swiftc -swift-version 5 -typecheck -parse-as-library \
  -module-name CarWithinSourceUnit -I "$sdk/Modules" -I "$transport/Modules" \
  -import-objc-header Sources/CTDSCarKitCrypto/include/TDSCarKitCrypto.h \
  Sources/TDSCarKitCore/*.swift Sources/TDSCarKitCore/Vendor/BigInt/*.swift \
  App/ProjectionAudioSession.swift App/ProjectionDisplayCompatibility.swift \
  App/DerPlay/Adapters/ReceiverProjectionSource.swift "${files[@]}"
echo 'PASS: actual local CarWithin projection source unit typechecked independently of product configuration and UI (macOS SDK)'
