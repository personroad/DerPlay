#!/bin/bash
# Build the same locked provider for real iPhoneOS, including iOS-only audio
# paths, and require a separately linked dynamic-library consumer. No signing,
# simulator launch or production application modification is performed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
command -v xcodebuild >/dev/null && command -v xcrun >/dev/null || { echo 'Apple SDK/Xcode required for iPhoneOS provider linkage' >&2; exit 127; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
python3 "$root/Tools/prepare_carwithin_native_unit.py" "$work"
evidence="${DERPLAY_IOS_UNIT_EVIDENCE_DIR:-$work/evidence}"
mkdir -p "$evidence"
cp "$work/SourceEvidence.json" "$evidence/SourceEvidence.json"
cd "$work/CarWithinIOSConsumer"
xcodebuild -list -json > "$evidence/schemes.json"
xcodebuild -scheme CarWithinIOSConsumer -configuration Release -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath "$work/derived" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | tee "$evidence/build.log"
products="$work/derived/Build/Products/Release-iphoneos"
locate_product() {
    local product="$1" candidate
    for candidate in "$products/lib$product.dylib" "$products/$product.framework/$product"; do
        if [[ -f "$candidate" ]]; then printf '%s\n' "$candidate"; return 0; fi
    done
    echo "Missing dynamic product: $product" >&2; return 1
}
consumer="$(locate_product CarWithinIOSConsumer)"
provider="$(locate_product CarWithinNativeUnit)"
shared="$(locate_product DerPlayNativeBoundary)"
sdk="$(locate_product DerPlayIntegrationContracts)"
xcrun otool -L "$consumer" | tee "$evidence/linkage.txt"
grep -Eq 'libCarWithinNativeUnit\.dylib|CarWithinNativeUnit\.framework/CarWithinNativeUnit' "$evidence/linkage.txt"
xcrun otool -L "$provider" | tee "$evidence/provider-links.txt"
grep -F "$(basename "$shared")" "$evidence/provider-links.txt"
grep -F "$(basename "$sdk")" "$evidence/provider-links.txt"
for pair in "$provider" "$consumer" "$shared" "$sdk"; do
    xcrun vtool -show-build "$pair" | tee -a "$evidence/platform.txt"
done
# Both linked outputs must be actual iPhoneOS Mach-O binaries, not macOS or simulator.
[[ "$(grep -Ec 'platform[[:space:]]+IOS[[:space:]]*$' "$evidence/platform.txt")" -ge 4 ]]
printf 'PASS: independent actual CarWithin provider and external iPhoneOS consumer linked; execution and production app linkage not tested.\n'
