#!/bin/bash
# Actual candidate app and native frameworks; never changes the stable project,
# signs, installs a physical device, pushes, publishes or merges a branch.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-}"
[[ "$mode" == bundled || "$mode" == absent || "$mode" == prebuilt || "$mode" == provider-only || "$mode" == external-prebuilt ]] || { echo 'Usage: build_native_link_candidate.sh bundled|absent|prebuilt|provider-only <fresh-output-dir> OR external-prebuilt <fresh-output-dir> <provider-evidence-dir>' >&2; exit 2; }
external="${3:-}"
if [[ "$mode" == external-prebuilt ]]; then
    [[ $# == 3 && -d "$external" ]] || { echo 'External provider evidence directory required' >&2; exit 2; }
    external="$(cd "$external" && pwd)"
else
    [[ $# -le 2 ]] || { echo 'Unexpected provider argument' >&2; exit 2; }
fi
out="${2:-$root/build/native-link-$mode}"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
# Include dotfiles; interrupted provider builds may not have written build.log.
shopt -s nullglob dotglob
for existing in "$out"/*; do
    echo 'Choose a fresh evidence directory' >&2; exit 2
done
shopt -u nullglob dotglob
cd "$root"
git rev-parse HEAD > "$out/commit.txt"
git status --porcelain > "$out/worktree.txt"
command -v xcodebuild >/dev/null && command -v xcrun >/dev/null || { echo 'Apple SDK/Xcode required for candidate product and framework linkage' | tee "$out/BLOCKED.txt" >&2; exit 127; }
python3 Tools/carwithin_source_unit.py --verify-lock
if [[ "$mode" == provider-only || "$mode" == external-prebuilt ]]; then
    [[ ! -s "$out/worktree.txt" ]] || { echo 'Separate provider builds require a clean source checkout' >&2; exit 2; }
fi
if [[ "$mode" == prebuilt || "$mode" == provider-only ]]; then
    # Compile the provider + native shared owner without building an App.
    python3 Tools/generate_project.py --native-link bundled
    xcodebuild -project TDSCarKit-NativeCandidate.xcodeproj -scheme CarWithinNativeUnit -configuration Release -sdk iphoneos \
        -destination 'generic/platform=iOS' -derivedDataPath "$out/provider-derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
        build 2>&1 | tee "$out/provider-build.log"
    products="$out/provider-derived/Build/Products/Release-iphoneos"
    test ! -e "$products/TDSCarKit.app" && test ! -e "$products/ProjectionWidget.appex"
    mkdir "$out/prebuilt-frameworks"
    for framework in CarWithinNativeUnit DerPlayNativeBoundary; do
        ditto "$products/$framework.framework" "$out/prebuilt-frameworks/$framework.framework"
        test -f "$out/prebuilt-frameworks/$framework.framework/$framework"
    done
    # Exact provider-side public module must not require the private transport
    # or crypto implementation module. The host has no such package target.
    interfaces="$out/prebuilt-frameworks/CarWithinNativeUnit.framework/Modules/CarWithinNativeUnit.swiftmodule"
    find "$interfaces" -name '*.swiftinterface' -not -name '*.private.swiftinterface' -not -name '*.package.swiftinterface' -print > "$out/provider-interfaces.txt"
    test -s "$out/provider-interfaces.txt"
    while IFS= read -r interface; do
        if grep -Eq '^([^ ]+ )*import (DerPlayCarWithinTransport|CTDSCarKitCrypto)([[:space:]]|$)' "$interface"; then
            echo 'Private provider dependency leaked through public module interface' >&2; exit 1
        fi
    done < "$out/provider-interfaces.txt"
    # The provider-only build and host build intentionally use one toolchain
    # and SDK. Do not claim cross-toolchain Swift ABI compatibility.
    xcodebuild -version > "$out/toolchain.txt"
    xcrun --sdk iphoneos --show-sdk-version >> "$out/toolchain.txt"
    xcrun --sdk iphoneos --show-sdk-build-version >> "$out/toolchain.txt"
    xcrun swiftc --version >> "$out/toolchain.txt"
    shasum -a 256 "$out/prebuilt-frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit" \
        "$out/prebuilt-frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary" > "$out/prebuilt-binaries.sha256"
    if [[ "$mode" == provider-only ]]; then
        for name in CarWithinNativeUnit DerPlayNativeBoundary; do
            binary="$out/prebuilt-frameworks/$name.framework/$name"
            xcrun vtool -show-build "$binary" > "$out/$name-platform.txt"
            grep -E 'platform[[:space:]]+IOS[[:space:]]*$' "$out/$name-platform.txt"
        done
        python3 Tools/native_provider_artifact.py record "$out" > "$out/provider-source-identity.json"
        printf 'PASS: provider/shared framework export, no App build. Consumer link/runtime acceptance remains open.\n'
        exit 0
    fi
    python3 Tools/generate_project.py --native-link prebuilt --native-frameworks "$out/prebuilt-frameworks"
    project=TDSCarKit-NativePrebuilt.xcodeproj; configuration=Release; sdk=iphoneos; destination='generic/platform=iOS'
elif [[ "$mode" == external-prebuilt ]]; then
    # Only consume a separately exported pair; never silently rebuild the
    # current provider when a different committed provider is requested.
    xcodebuild -version > "$out/toolchain.txt"
    xcrun --sdk iphoneos --show-sdk-version >> "$out/toolchain.txt"
    xcrun --sdk iphoneos --show-sdk-build-version >> "$out/toolchain.txt"
    xcrun swiftc --version >> "$out/toolchain.txt"
    python3 Tools/native_provider_artifact.py verify "$external" "$out/toolchain.txt" --require-different-provider > "$out/external-provider-admission.json"
    ditto "$external/prebuilt-frameworks" "$out/prebuilt-frameworks"
    cp "$external/provider-artifact.json" "$out/provider-artifact.json"
    python3 Tools/native_provider_artifact.py verify "$out" "$out/toolchain.txt" --require-different-provider > "$out/external-provider-copied.json"
    interfaces="$out/prebuilt-frameworks/CarWithinNativeUnit.framework/Modules/CarWithinNativeUnit.swiftmodule"
    find "$interfaces" -name '*.swiftinterface' -not -name '*.private.swiftinterface' -not -name '*.package.swiftinterface' -print > "$out/provider-interfaces.txt"
    test -s "$out/provider-interfaces.txt"
    while IFS= read -r interface; do
        if grep -Eq '^([^ ]+ )*import (DerPlayCarWithinTransport|CTDSCarKitCrypto)([[:space:]]|$)' "$interface"; then
            echo 'Private provider dependency leaked through public module interface' >&2; exit 1
        fi
    done < "$out/provider-interfaces.txt"
    shasum -a 256 "$out/prebuilt-frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit" \
        "$out/prebuilt-frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary" > "$out/prebuilt-binaries.sha256"
    python3 Tools/generate_project.py --native-link prebuilt --native-frameworks "$out/prebuilt-frameworks"
    project=TDSCarKit-NativePrebuilt.xcodeproj; configuration=Release; sdk=iphoneos; destination='generic/platform=iOS'
elif [[ "$mode" == bundled ]]; then
    python3 Tools/generate_project.py --native-link bundled
    project=TDSCarKit-NativeCandidate.xcodeproj; configuration=Release; sdk=iphoneos; destination='generic/platform=iOS'
else
    python3 Tools/generate_project.py --native-link absent
    project=TDSCarKit-NativeAbsent.xcodeproj; configuration=Debug; sdk=iphonesimulator; destination='generic/platform=iOS Simulator'
fi
shasum -a 256 "$project/project.pbxproj" > "$out/project.sha256"
# Keep evidence/DerivedData fresh. Only Xcode's content-addressed compilation
# cache may be restored; never reuse an old App or framework as the output.
cache_args=()
if [[ -n "${DERPLAY_COMPILATION_CACHE_DIR:-}" ]]; then
    [[ "$mode" == bundled ]] || { echo 'Compilation cache is restricted to bundled development builds' >&2; exit 2; }
    mkdir -p "$DERPLAY_COMPILATION_CACHE_DIR"
    cache_dir="$(cd "$DERPLAY_COMPILATION_CACHE_DIR" && pwd)"
    case "$cache_dir/" in "$out/"*) echo 'Cache must be outside fresh evidence directory' >&2; exit 2;; esac
    cache_args=(COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES "COMPILATION_CACHE_CAS_PATH=$cache_dir")
    printf 'Compilation cache: %s\n' "$cache_dir" | tee "$out/cache.txt"
fi
# Apple timing summary and heartbeat distinguish slow Swift work from a stall.
python3 Tools/monitor_xcode_build.py -- xcodebuild -project "$project" -scheme TDSCarKit -configuration "$configuration" -sdk "$sdk" \
    -destination "$destination" -derivedDataPath "$out/derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO \
    ${cache_args[@]+"${cache_args[@]}"} -showBuildTimingSummary build 2>&1 | tee "$out/build.log"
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
if [[ "$mode" != absent ]]; then
    test -f "$provider"
    grep -F 'CarWithinNativeUnit.framework/CarWithinNativeUnit' "$out/app-links.txt"
    xcrun otool -L "$provider" | tee "$out/provider-links.txt"
    grep -F 'DerPlayNativeBoundary.framework/DerPlayNativeBoundary' "$out/provider-links.txt"
    grep -F "$sdk_name" "$out/provider-links.txt"
    xcrun nm -gU "$provider" > "$out/provider-defined.txt"
    python3 Tools/verify_native_provider_symbols.py "$out/app-defined.txt" "$out/shared-defined.txt" "$out/provider-defined.txt"
    if grep -Eq '[[:space:]](_tds_car_kit_aes_ctr|_tds_dl_aes_cbc)$' "$out/provider-defined.txt"; then echo 'Provider duplicated shared crypto' >&2; exit 1; fi
    for binary in "$main" "$shared" "$provider" "$sdk_bin"; do xcrun vtool -show-build "$binary"; done | tee "$out/platforms.txt"
    test "$(grep -Ec 'platform[[:space:]]+IOS[[:space:]]*$' "$out/platforms.txt")" -ge 4
    # An independently built framework must be the exact framework embedded by
    # the app-only target (no signing or stripping in this acceptance build).
    if [[ "$mode" == prebuilt || "$mode" == external-prebuilt ]]; then
        shasum -a 256 -c "$out/prebuilt-binaries.sha256"
        cmp "$provider" "$out/prebuilt-frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit"
        cmp "$shared" "$out/prebuilt-frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary"
        if grep -Fq 'DerPlayCarWithinTransport' "$out/app-links.txt" "$out/provider-links.txt"; then echo 'Private transport is not embedded in provider' >&2; exit 1; fi
        if [[ "$mode" == external-prebuilt ]]; then
            python3 Tools/native_provider_artifact.py verify "$out" "$out/toolchain.txt" --require-different-provider > "$out/external-provider-final.json"
        fi
        printf 'PASS: independently built provider/shared binary pair embedded unchanged by the app-only project. Runtime compatibility remains unverified.\n'
    else
        printf 'PASS: actual iPhoneOS product, separately embedded provider, single shared native/SDK linkage. Hardware runtime remains unverified.\n'
    fi
else
    test ! -e "$provider"
    python3 Tools/verify_native_provider_symbols.py "$out/app-defined.txt" "$out/shared-defined.txt"
    if grep -Fq 'CarWithinNativeUnit' "$out/app-links.txt" "$out/shared-links.txt"; then echo 'Absent host still links CarWithin' >&2; exit 1; fi
    bash Tools/launch_engine_absent_host.sh --built-app "$app" 2>&1 | tee "$out/launch.log"
    printf 'PASS: actual framework-absent product linked and started on a disposable simulator.\n'
fi
