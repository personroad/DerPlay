#!/bin/bash
# Build the candidate provider and shared native owner as distinct dynamic
# libraries, and link/run an external Core-owned lifecycle consumer.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
evidence_dir="${DERPLAY_NATIVE_UNIT_EVIDENCE_DIR:-$work/evidence}"
mkdir -p "$evidence_dir"
evidence_dir="$(cd "$evidence_dir" && pwd)"
shopt -s nullglob dotglob
for existing in "$evidence_dir"/*; do
    echo 'Choose a fresh evidence directory' >&2; exit 2
done
shopt -u nullglob dotglob
git rev-parse HEAD > "$evidence_dir/commit.txt"
git status --porcelain > "$evidence_dir/worktree.txt"
command -v xcrun >/dev/null || { echo 'Apple SDK/xcrun required for real provider compilation and linkage' | tee "$evidence_dir/BLOCKED.txt" >&2; exit 127; }
python3 Tools/prepare_carwithin_native_unit.py "$work"
consumer="$work/CarWithinNativeConsumer"
cp "$work/SourceEvidence.json" "$evidence_dir/SourceEvidence.json"
swift build --package-path "$consumer" --scratch-path "$work/build" --product CarWithinNativeConsumer 2>&1 | tee "$evidence_dir/build.log"
bin="$(swift build --package-path "$consumer" --scratch-path "$work/build" --show-bin-path)"
test -f "$bin/libCarWithinNativeUnit.dylib" && test -f "$bin/libDerPlayNativeBoundary.dylib" && test -f "$bin/libDerPlayIntegrationContracts.dylib"
# The external executable must really load the provider library; compiling a
# second copy of the engine into the consumer is not an independent link.
xcrun otool -L "$bin/CarWithinNativeConsumer" | tee "$evidence_dir/linkage.txt"
grep -F 'libCarWithinNativeUnit.dylib' "$evidence_dir/linkage.txt" >/dev/null
grep -F 'libDerPlayNativeBoundary.dylib' "$evidence_dir/linkage.txt" >/dev/null
grep -F 'libDerPlayIntegrationContracts.dylib' "$evidence_dir/linkage.txt" >/dev/null
xcrun otool -L "$bin/libCarWithinNativeUnit.dylib" | tee "$evidence_dir/provider-links.txt"
grep -F 'libDerPlayNativeBoundary.dylib' "$evidence_dir/provider-links.txt"
grep -F 'libDerPlayIntegrationContracts.dylib' "$evidence_dir/provider-links.txt"
xcrun nm -gU "$bin/libDerPlayNativeBoundary.dylib" > "$evidence_dir/shared-defined.txt"
xcrun nm -gU "$bin/libCarWithinNativeUnit.dylib" > "$evidence_dir/provider-defined.txt"
for symbol in _tds_car_kit_aes_ctr _tds_dl_aes_cbc; do
  grep -E "[[:space:]]${symbol}$" "$evidence_dir/shared-defined.txt"
  if grep -Eq "[[:space:]]${symbol}$" "$evidence_dir/provider-defined.txt"; then echo "Duplicate crypto owner: $symbol" >&2; exit 1; fi
done
DYLD_LIBRARY_PATH="$bin${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" "$bin/CarWithinNativeConsumer" | tee "$evidence_dir/consumer.log"
