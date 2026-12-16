#!/bin/bash
# Actual candidate app and native frameworks; never changes the stable project,
# signs, installs a physical device, pushes, publishes or merges a branch.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-}"
[[ "$mode" == bundled || "$mode" == absent ]] || { echo 'Usage: build_native_link_candidate.sh bundled|absent <fresh-output-dir>' >&2; exit 2; }
out="${2:-$root/build/native-link-$mode}"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
[[ ! -e "$out/build.log" ]] || { echo 'Choose a fresh evidence directory' >&2; exit 2; }
cd "$root"
git rev-parse HEAD > "$out/commit.txt"
git status --porcelain > "$out/worktree.txt"
command -v xcodebuild >/dev/null && command -v xcrun >/dev/null || { echo 'Apple SDK/Xcode required for candidate product and framework linkage' | tee "$out/BLOCKED.txt" >&2; exit 127; }
python3 Tools/carwithin_source_unit.py --verify-lock
python3 Tools/generate_project.py --native-link "$mode"
if [[ "$mode" == bundled ]]; then
    project=TDSCarKit-NativeCandidate.xcodeproj; configuration=Release; sdk=iphoneos; destination='generic/platform=iOS'
else
    project=TDSCarKit-NativeAbsent.xcodeproj; configuration=Debug; sdk=iphonesimulator; destination='generic/platform=iOS Simulator'
fi
shasum -a 256 "$project/project.pbxproj" > "$out/project.sha256"
xcodebuild -project "$project" -scheme TDSCarKit -configuration "$configuration" -sdk "$sdk" \
    -destination "$destination" -derivedDataPath "$out/derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    build 2>&1 | tee "$out/build.log"
app="$out/derived/Build/Products/$configuration-$sdk/TDSCarKit.app"
python3 Tools/verify_derplay_identity.py --built-app "$app"
main="$app/TDSCarKit"
shared="$app/Frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary"
provider="$app/Frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit"
test -f "$main" && test -f "$shared"
xcrun otool -L "$main" | tee "$out/app-links.txt"
xcrun otool -L "$shared" | tee "$out/shared-links.txt"
# Require shared native and SDK dynamic products to actually load from the app.
grep -F 'DerPlayNativeBoundary.framework/DerPlayNativeBoundary' "$out/app-links.txt"
locate_sdk() {
    for path in "$app/Frameworks/DerPlayIntegrationContracts.framework/DerPlayIntegrationContracts" "$app/Frameworks/libDerPlayIntegrationContracts.dylib"; do
        if [[ -f "$path" ]]; then printf '%s\n' "$path"; return 0; fi
    done
    return 1
}
sdk_bin="$(locate_sdk)" || { echo 'SDK dynamic binary is not embedded' >&2; exit 1; }
sdk_name="$(basename "$sdk_bin")"
grep -F "$sdk_name" "$out/app-links.txt"
grep -F "$sdk_name" "$out/shared-links.txt"
# Crypto bridge C definitions must live once in the shared boundary, not in the App or provider.
xcrun nm -gU "$shared" > "$out/shared-defined.txt"
xcrun nm -gU "$main" > "$out/app-defined.txt"
for symbol in _tds_car_kit_aes_ctr _tds_dl_aes_cbc; do
    grep -E "[[:space:]]${symbol}$" "$out/shared-defined.txt"
    if grep -Eq "[[:space:]]${symbol}$" "$out/app-defined.txt"; then echo "Duplicate native symbol in App: $symbol" >&2; exit 1; fi
done
if grep -Fq CarWithinProviderEntry "$out/app-defined.txt" "$out/shared-defined.txt"; then echo "Provider entry duplicated outside provider" >&2; exit 1; fi
if [[ "$mode" == bundled ]]; then
    test -f "$provider"
    grep -F 'CarWithinNativeUnit.framework/CarWithinNativeUnit' "$out/app-links.txt"
    xcrun otool -L "$provider" | tee "$out/provider-links.txt"
    grep -F 'DerPlayNativeBoundary.framework/DerPlayNativeBoundary' "$out/provider-links.txt"
    grep -F "$sdk_name" "$out/provider-links.txt"
    xcrun nm -gU "$provider" > "$out/provider-defined.txt"
    grep -F 'CarWithinProviderEntry' "$out/provider-defined.txt"
    if grep -Eq '[[:space:]](_tds_car_kit_aes_ctr|_tds_dl_aes_cbc)$' "$out/provider-defined.txt"; then echo 'Provider duplicated shared crypto' >&2; exit 1; fi
    for binary in "$main" "$shared" "$provider" "$sdk_bin"; do xcrun vtool -show-build "$binary"; done | tee "$out/platforms.txt"
    test "$(grep -Ec 'platform[[:space:]]+IOS[[:space:]]*$' "$out/platforms.txt")" -ge 4
    printf 'PASS: actual iPhoneOS product, separately embedded provider, single shared native/SDK linkage. Hardware runtime remains unverified.\n'
else
    test ! -e "$provider"
    if grep -Fq 'CarWithinNativeUnit' "$out/app-links.txt" "$out/shared-links.txt"; then echo 'Absent host still links CarWithin' >&2; exit 1; fi
    bash Tools/launch_engine_absent_host.sh --built-app "$app" 2>&1 | tee "$out/launch.log"
    printf 'PASS: actual framework-absent product linked and started on a disposable simulator.\n'
fi
