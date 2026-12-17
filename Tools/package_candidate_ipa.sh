#!/bin/bash
# Package only the verified bundled iPhoneOS product, never the legacy fallback.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 2 ]] || exit 2
app="$1"; out="$2"
for bin in "$app/TDSCarKit" "$app/PlugIns/ProjectionWidget.appex/ProjectionWidget" "$app/Frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit" "$app/Frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary" "$app/Frameworks/DerPlayIntegrationContracts.framework/DerPlayIntegrationContracts"; do
  test -f "$bin"
  xcrun lipo "$bin" -verify_arch arm64
  xcrun vtool -show-build "$bin" | grep -E 'platform[[:space:]]+IOS[[:space:]]*$'
done
bash Tools/package_unsigned_ipa.sh "$app" "$out" SHA256.txt
(cd "$out"; shasum -a 256 -c SHA256.txt)
python3 - "$out" <<'PY'
import json, os, pathlib, platform, plistlib, subprocess, sys
out=pathlib.Path(sys.argv[1]); build=plistlib.load(open('App/Info.plist','rb'))['CFBundleVersion']
name=f'DerPlay-Build{build}-unsigned.ipa'
assert (out/name).is_file()
(out/'delivery.json').write_text(json.dumps(dict(build=int(build),commit=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),runId=os.environ.get('GITHUB_RUN_ID',''),mode='bundled',signing='unsigned',ipa=name,runner=os.environ.get('DERPLAY_SELECTED_RUNNER',''),hostArch=platform.machine()),indent=2)+'\n')
PY
