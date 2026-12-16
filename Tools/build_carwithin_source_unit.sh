#!/bin/bash
# Build the real provider as a separate dynamic library and link/run an external
# consumer. The normal iOS app retains its proven source integration until Apple
# validation of the shared native type boundary; this is not that app build.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
command -v xcrun >/dev/null || { echo 'Apple SDK/xcrun required for real provider compilation and linkage' >&2; exit 127; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
python3 Tools/prepare_carwithin_native_unit.py "$work"
consumer="$work/CarWithinNativeConsumer"
evidence_dir="${DERPLAY_NATIVE_UNIT_EVIDENCE_DIR:-$work/evidence}"
mkdir -p "$evidence_dir"
cp "$work/SourceEvidence.json" "$evidence_dir/SourceEvidence.json"
swift build --package-path "$consumer" --scratch-path "$work/build" --product CarWithinNativeConsumer 2>&1 | tee "$evidence_dir/build.log"
bin="$(swift build --package-path "$consumer" --scratch-path "$work/build" --show-bin-path)"
test -f "$bin/libCarWithinNativeUnit.dylib"
# The external executable must really load the provider library; compiling a
# second copy of the engine into the consumer is not an independent link.
xcrun otool -L "$bin/CarWithinNativeConsumer" | tee "$evidence_dir/linkage.txt"
grep -F 'libCarWithinNativeUnit.dylib' "$evidence_dir/linkage.txt" >/dev/null
DYLD_LIBRARY_PATH="$bin${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" "$bin/CarWithinNativeConsumer" | tee "$evidence_dir/consumer.log"
