#!/bin/bash
# Both Apple build entry points use the verified application build number.
# Package the actual unsigned .app with the original ditto/zip behavior.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ $# == 3 ]] || { echo "Usage: $0 app-path output-dir checksum-name" >&2; exit 2; }
app="$(cd "$1" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
case "$3" in SHA256.txt|IPA-SHA256.txt) ;; *) echo 'Invalid checksum name' >&2; exit 2;; esac
python3 "$root/Tools/verify_derplay_identity.py" --built-app "$app"
build="$(python3 - "$app/Info.plist" <<'PY'
import plistlib, re, sys
with open(sys.argv[1], 'rb') as f:
    info = plistlib.load(f)
    build = info['CFBundleVersion']
    version = info['CFBundleShortVersionString']
if not isinstance(version, str) or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
    raise SystemExit('Invalid app version')
if not isinstance(build, str) or not re.fullmatch(r'[1-9][0-9]*', build):
    raise SystemExit('Invalid app build number')
print(f"DerPlay{version}bulid{int(build):03d}" if int(build) >= 255 else f"DerPlay{int(build):03d}" if int(build) >= 253 else version + "Build" + f"{int(build):03d}")
PY
)"
name="${build}.ipa"
[[ ! -e "$out/$name" && ! -e "$out/$3" ]] || { echo 'Refusing to overwrite an existing IPA or checksum' >&2; exit 2; }
stage="$(mktemp -d "$out/.ipa-package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app" "$stage/Payload/DerPlay.app"
(cd "$stage"; zip -qry "$name" Payload; unzip -t "$name"; shasum -a 256 "$name" > "$3")
mv "$stage/$name" "$stage/$3" "$out/"
printf 'Unsigned IPA: %s\n' "$out/$name"
