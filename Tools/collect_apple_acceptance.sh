#!/bin/bash
# Collect independent acceptance gates even if one fails. No signing/pushing/installing on physical devices.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
out="${1:-$root/build/apple-acceptance-$(date +%Y%m%d-%H%M%S)}"
mode="${2:-full}"
[[ "$mode" == full || "$mode" == --architecture-only ]] || { echo "Unknown mode: $mode" >&2; exit 2; }
# Do not silently fall back to the stable source-linked project. Local branch
# wins; CI checkout is detached and must identify the exact checked-out commit.
branch="$(git symbolic-ref --quiet --short HEAD || true)"
if [[ -z "$branch" ]]; then
    [[ -n "${GITHUB_REF_NAME:-}" && "${GITHUB_SHA:-}" == "$(git rev-parse HEAD)" ]] || { echo 'Detached HEAD: check out the intended branch before acceptance' >&2; exit 2; }
    branch="$GITHUB_REF_NAME"
fi
mkdir -p "$out"
out="$(cd "$out" && pwd)"
shopt -s nullglob dotglob
for existing in "$out"/*; do
    echo 'Choose a fresh evidence directory' >&2; exit 2
done
shopt -u nullglob dotglob
# Always bind logs to the source tree. Source-only archive has no .git; use a bundle checkout instead.
git rev-parse HEAD > "$out/commit.txt"
printf '%s\n' "$branch" > "$out/branch.txt"
git status --porcelain > "$out/worktree-before.txt"
printf 'gate\texit_code\n' > "$out/results.tsv"
run_gate() {
    local name="$1" rc=0
    shift
    printf '\n=== %s ===\n' "$name"
    "$@" > "$out/$name.log" 2>&1 || rc=$?
    printf '%s\t%s\n' "$name" "$rc" | tee -a "$out/results.tsv"
    tail -n 12 "$out/$name.log" || true
}
run_gate environment bash -c 'uname -a; command -v xcodebuild && xcodebuild -version && xcrun --sdk iphoneos --show-sdk-version && swift --version'
run_gate source_checks bash -c 'python3 Tools/verify_upstream_snapshots.py && python3 Tools/carwithin_engine_revisions.py verify && python3 Tools/carwithin_source_unit.py --verify-lock && python3 Tools/verify_architecture_ownership.py'
case "$branch" in
    candidate/*|takeover/*)
        # Match the candidate CI matrix, including prebuilt and actual absent
        # launch. Run all independent gates even when the Apple SDK is absent.
        # No legacy project or unsigned IPA fallback in either collector mode.
        for native_mode in bundled absent prebuilt; do
            run_gate "candidate_$native_mode" bash Tools/build_native_link_candidate.sh "$native_mode" "$out/candidate-$native_mode"
        done
        run_gate candidate_standalone env DERPLAY_NATIVE_UNIT_EVIDENCE_DIR="$out/candidate-standalone" bash Tools/build_carwithin_source_unit.sh
        # The four build modes alone do not prove that a different full
        # historical engine can run and roll back on the same native host.
        run_gate candidate_binary_revision python3 Tools/test_carwithin_binary_revision_cycle.py "$out/candidate-binary-revision"
        if [[ "$mode" == full ]]; then
            run_gate candidate_product_shell bash Tools/test_derplay_transplants.sh
            run_gate candidate_product_settings bash Tools/test_derplay_settings_fusion.sh
            run_gate candidate_bms_provider python3 Tools/test_coarse_bms_provider.py
            if command -v xcodebuild >/dev/null && command -v xcrun >/dev/null; then
                run_gate candidate_bms_protocol bash Tools/test_bms.sh
                run_gate candidate_bms_display bash Tools/test_bms_display.sh
            else
                run_gate candidate_bms_protocol bash -c 'echo "Apple CommonCrypto/Security required" >&2; exit 127'
                run_gate candidate_bms_display bash -c 'echo "Apple CoreGraphics/CoreText required" >&2; exit 127'
            fi
        fi
        git status --porcelain > "$out/worktree-after.txt"
        printf 'Evidence: %s\n' "$out"
        if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
            echo 'Apple SDK/Xcode unavailable; candidate Apple gates blocked.' | tee "$out/BLOCKED.txt"
            exit 127
        fi
        awk -F '\t' 'NR>1 && $2!=0 {failed=1} END {exit failed?1:0}' "$out/results.tsv"
        exit $?
        ;;
esac
if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
    printf 'Apple SDK/Xcode unavailable; Apple gates were not run.\n' | tee "$out/BLOCKED.txt"
    exit 127
fi
run_gate project python3 Tools/generate_project.py
if [[ "$mode" == full ]]; then
run_gate normal_ios xcodebuild -project "$root/TDSCarKit.xcodeproj" -scheme TDSCarKit -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/normal-derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
if awk -F '\t' '$1=="normal_ios" && $2==0 {ok=1} END {exit !ok}' "$out/results.tsv"; then
    app="$out/normal-derived/Build/Products/Release-iphoneos/TDSCarKit.app"
    run_gate built_identity python3 Tools/verify_derplay_identity.py --built-app "$app"
    # Do not package after identity mismatch. This unsigned IPA still requires local authorized signing.
    if awk -F '\t' '$1=="built_identity" && $2==0 {ok=1} END {exit !ok}' "$out/results.tsv"; then
        run_gate unsigned_ipa bash Tools/package_unsigned_ipa.sh "$app" "$out" IPA-SHA256.txt
    fi
fi
fi
run_gate native_engine env DERPLAY_NATIVE_UNIT_EVIDENCE_DIR="$out/native-engine" bash Tools/build_carwithin_source_unit.sh
run_gate native_engine_ios_link env DERPLAY_IOS_UNIT_EVIDENCE_DIR="$out/native-engine-ios" bash Tools/build_carwithin_ios_link.sh
run_gate absent_host env DERPLAY_ENGINE_ABSENT_DERIVED_DATA="$out/absent-derived" bash Tools/build_engine_absent_host.sh
# This script creates/deletes only a disposable simulator. Independent of the unsigned device IPA.
if awk -F '\t' '$1=="absent_host" && $2==0 {ok=1} END {exit !ok}' "$out/results.tsv"; then
    run_gate absent_launch bash Tools/launch_engine_absent_host.sh --built-app "$out/absent-derived/Build/Products/Debug-iphonesimulator/TDSCarKit.app"
else
    run_gate absent_launch bash -c 'echo "Blocked: engine-excluded application did not build; launch not attempted." >&2; exit 125'
fi
git status --porcelain > "$out/worktree-after.txt"
printf 'Evidence: %s\n' "$out"
printf 'Device signing, actual iPhone/vehicle/BMS tests and real upstream upgrade are NOT covered.\n'
awk -F '\t' 'NR>1 && $2!=0 {failed=1} END {exit failed?1:0}' "$out/results.tsv"
