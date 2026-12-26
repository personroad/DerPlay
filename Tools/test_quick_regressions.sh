#!/usr/bin/env bash
# Portable quick gates run on Ubuntu so the macOS runner only builds the iPhoneOS app.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$root/build/quick-tests}"
mkdir -p "$out"
cd "$root"
run_gate() {
  local name="$1"; shift
  printf '\n===== %s =====\n' "$name" | tee "$out/$name.log"
  "$@" 2>&1 | tee -a "$out/$name.log"
}
command -v swift >/dev/null || { echo 'Swift toolchain is required on the portable regression runner' >&2; exit 127; }
swift --version | tee "$out/swift-version.log"
run_gate core swift test --package-path Modules/DerPlayCore -c release
run_gate sdk swift test --package-path Modules/DerPlayIntegrationContracts -c release
run_gate pxc swift test --package-path Modules/DerPlayAutomotiveEasyConn -c release
run_gate bms-provider python3 Tools/test_coarse_bms_provider.py
run_gate kcp-numeric python3 Tools/test_kcp_numeric.py
run_gate siri-actor python3 Tools/test_siri_probe_actor.py
run_gate abi-audit python3 Tools/test_audit_native_abi.py
run_gate apple-abi-interface-parser python3 Tools/test_apple_abi_evolution_trial_parser.py
run_gate projection-control-forward-compat python3 Tools/test_projection_control_unknown_case.py
run_gate build-observability python3 Tools/test_build_observability.py
run_gate simulator-lifecycle python3 Tools/test_ci_simulator_lifecycle.py
printf 'PASS: Core, SDK, PXC, BMS, KCP, Siri actor, ABI interface collection and forward-compatibility quick regressions\n' | tee "$out/summary.log"
