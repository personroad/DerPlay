#!/bin/bash
# Package only the verified bundled iPhoneOS product, never the legacy fallback.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 2 ]] || exit 2
app="$1"; out="$2"
case "${DERPLAY_VALIDATION_PROFILE:-full}" in quick|full) ;; *) echo "Invalid validation profile" >&2; exit 2 ;; esac
printf '[IPA] Verify five embedded iPhoneOS binaries\n'
python3 Tools/verify_candidate_ipa_binaries.py "$app"
printf '[IPA] Verify identity, copy app, compress and test ZIP\n'
bash -x Tools/package_unsigned_ipa.sh "$app" "$out" SHA256.txt
printf '[IPA] Verify SHA256\n'
(cd "$out"; shasum -a 256 -c SHA256.txt)
printf '[IPA] Write delivery metadata\n'
python3 - "$out" <<'PY'
import json, os, pathlib, platform, plistlib, subprocess, sys
out=pathlib.Path(sys.argv[1]); build=plistlib.load(open('App/Info.plist','rb'))['CFBundleVersion']
profile=os.environ.get('DERPLAY_VALIDATION_PROFILE','full')
assert profile in ('quick','full'), 'Invalid validation profile'
name=f'DerPlay-Build{build}-unsigned.ipa'
assert (out/name).is_file()
(out/'delivery.json').write_text(json.dumps(dict(build=int(build),commit=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),runId=os.environ.get('GITHUB_RUN_ID',''),mode='bundled',validationProfile=profile,signing='unsigned',ipa=name,runner=os.environ.get('DERPLAY_SELECTED_RUNNER',''),hostArch=platform.machine()),indent=2)+'\n')
PY
printf '[IPA] Complete\n'
