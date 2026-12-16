#!/bin/bash
# Real App/scene smoke, on a freshly created disposable simulator only.
# The engine source manifest supplies the entire provider/adapter exclusion;
# this is not proof of full binary independence.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
udid=""
cleanup() {
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
# Reuse the just-built engine-excluded product when called by the collector.
# Standalone invocation still builds the actual excluded app itself.
if [[ $# -eq 0 ]]; then
  export DERPLAY_ENGINE_ABSENT_DERIVED_DATA="$work/DerivedData"
  bash "$root/Tools/build_engine_absent_host.sh"
  app="$DERPLAY_ENGINE_ABSENT_DERIVED_DATA/Build/Products/Debug-iphonesimulator/TDSCarKit.app"
elif [[ $# -eq 2 && "$1" == --built-app ]]; then
  app="$2"
else
  echo 'Usage: launch_engine_absent_host.sh [--built-app path/to/TDSCarKit.app]' >&2
  exit 2
fi
test -d "$app"
# Select a compatible device type/runtime from installed available simulators;
# only use their metadata. Never boot, erase or install onto the existing device.
xcrun simctl list devices available -j > "$work/devices.json"
python3 - "$work/devices.json" > "$work/device.txt" <<'PY'
import json, sys
from pathlib import Path
values=json.loads(Path(sys.argv[1]).read_text())['devices']
for runtime, devices in sorted(values.items(), reverse=True):
    if '.iOS-' not in runtime: continue
    for device in devices:
        kind=device.get('deviceTypeIdentifier','')
        if device.get('isAvailable', True) and '.iPhone-' in kind:
            print(kind); print(runtime); sys.exit(0)
raise SystemExit('No available installed iPhone simulator device type/runtime')
PY
kind="$(sed -n '1p' "$work/device.txt")"
runtime="$(sed -n '2p' "$work/device.txt")"
udid="$(xcrun simctl create "DerPlay engine absent acceptance $$" "$kind" "$runtime")"
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
xcrun simctl launch "$udid" "$bundle"
container="$(xcrun simctl get_app_container "$udid" "$bundle" data)"
marker="$container/Library/Caches/DerPlayEngineAbsentReady.txt"
for _ in $(seq 1 30); do
  if [[ -f "$marker" ]] && diff -q "$marker" <(printf 'source=absent\nscene=visible\nprojection=unavailable\nautostart=disabled\n') >/dev/null; then
    printf 'PASS: actual engine-excluded app installed, launched and visible scene confirmed absent source, disabled projection and automatic startup\n'
    exit 0
  fi
  sleep 1
done
printf 'FAIL: process launch did not produce the real scene/no-source handshake\n' >&2
exit 1
