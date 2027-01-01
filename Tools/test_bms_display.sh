#!/usr/bin/env bash
# BMS bitmap overlays were removed by user decision; verify their absence and the native source-only canvas instead.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$project_root/Tools/test_bms_mode_display_policy.py"
bash "$project_root/Tools/test_ninebot_canvas.sh"
