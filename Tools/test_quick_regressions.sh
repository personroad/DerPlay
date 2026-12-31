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
run_gate bms-mode-display python3 Tools/test_bms_mode_display_policy.py
run_gate output-picture-telemetry python3 Tools/test_output_picture_telemetry.py
run_gate home-glass-dock python3 Tools/test_home_glass_dock.py
run_gate native-corner-mask python3 Tools/test_native_corner_mask.py
run_gate carlink-picture-bridge python3 Tools/test_carlink_picture_bridge.py
run_gate kcp-numeric python3 Tools/test_kcp_numeric.py
run_gate ninebot-picture-bridge python3 Tools/test_ninebot_picture_bridge.py
run_gate siri-actor python3 Tools/test_siri_probe_actor.py
run_gate projection-control-forward-compat python3 Tools/test_projection_control_unknown_case.py
run_gate build-observability python3 Tools/test_build_observability.py
run_gate native-input-sync python3 Tools/test_native_input_sync.py
run_gate carlife-preflight python3 Tools/test_carlife_video_negotiation.py
run_gate carlife-discovery-diagnostics python3 Tools/test_carlife_discovery_diagnostics.py
run_gate generic-easyconn-canvas-preflight python3 Tools/test_generic_easyconn_canvas_preflight.py
printf 'PASS: Core, SDK, PXC, BMS, KCP, Siri actor, CarLife discovery/preflight, generic EasyConn canvas preflight and forward-compatibility quick regressions\n' | tee "$out/summary.log"
