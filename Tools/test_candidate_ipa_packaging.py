#!/usr/bin/env python3
"""Exercise actual candidate packaging with mocked Apple commands, never a real IPA."""
import hashlib
import json
import os
import pathlib
import plistlib
import subprocess
import tempfile
import zipfile
from verify_candidate_ipa_binaries import BINARIES, apple_tool

ROOT = pathlib.Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    t = pathlib.Path(temp)
    app = t / 'TDSCarKit.app'
    for name in BINARIES:
        binary = app / name
        binary.parent.mkdir(parents=True, exist_ok=True)
        binary.write_bytes(b'mock only')
    info = plistlib.loads((ROOT / 'App/Info.plist').read_bytes())
    for path, identifier in [(app/'Info.plist', 'com.personroad.derplay'), (app/'PlugIns/ProjectionWidget.appex/Info.plist', 'com.personroad.derplay.ProjectionWidget')]:
        path.write_bytes(plistlib.dumps(dict(info, CFBundleIdentifier=identifier)))
    shim = t / 'bin'; shim.mkdir()
    for name, body in {
        'xcrun': '''#!/bin/sh
case "$1:$2" in
lipo:-archs) test -f "$3" || exit 3; printf '%s\\n' "${MOCK_ARCH:-arm64}";;
vtool:-show-build) test -f "$3" || exit 3; printf ' platform %s\\n' "${MOCK_PLATFORM:-IOS}";;
slow:*) exec sleep 3;;
*) exit 4;;
esac
''',
        'ditto': '#!/bin/sh\nexec cp -R "$1" "$2"\n',
    }.items():
        path = shim / name; path.write_text(body); path.chmod(0o755)
    env = dict(os.environ, PATH=str(shim)+os.pathsep+os.environ['PATH'])
    def package(name, **extra):
        return subprocess.run(['bash', str(ROOT/'Tools/package_candidate_ipa.sh'), str(app), str(t/name)], cwd=ROOT, env=dict(env, **extra), capture_output=True, text=True, timeout=30)
    good = package('good'); assert good.returncode == 0, good.stdout+good.stderr
    assert good.stdout.count('[IPA] PASS:') == 5 and '[IPA] Complete' in good.stdout
    name = f"DerPlay-Build{info['CFBundleVersion']}-unsigned.ipa"
    out = t/'good'; assert (out/'SHA256.txt').read_text().split() == [hashlib.sha256((out/name).read_bytes()).hexdigest(), name]
    meta = json.loads((out/'delivery.json').read_text())
    assert meta['ipa'] == name and meta['validationProfile'] == 'full'
    quick = package('quick', DERPLAY_VALIDATION_PROFILE='quick'); assert quick.returncode == 0, quick.stderr
    assert json.loads((t/'quick'/'delivery.json').read_text())['validationProfile'] == 'quick'
    bad = package('invalid', DERPLAY_VALIDATION_PROFILE='unknown'); assert bad.returncode == 2 and not (t/'invalid').exists()
    with zipfile.ZipFile(out/name) as archive:
        assert archive.testzip() is None
        assert all('Payload/TDSCarKit.app/'+name in archive.namelist() for name in BINARIES)
    for case, values, message in [('arch', {'MOCK_ARCH':'x86_64'}, 'Missing arm64'), ('platform', {'MOCK_PLATFORM':'IOSSIMULATOR'}, 'Missing iOS platform')]:
        bad = package(case, **values); assert bad.returncode and message in bad.stderr and not list((t/case).glob('*.ipa'))
    (app/BINARIES[-1]).unlink()
    bad = package('missing'); assert bad.returncode and 'Missing binary' in bad.stderr
    old = os.environ['PATH']; os.environ['PATH'] = env['PATH']
    try:
        try:
            apple_tool('slow', 'mock', timeout=0.1)
        except SystemExit as exc:
            assert 'Tool timeout' in str(exc)
        else:
            raise AssertionError('Stalled tool accepted')
    finally:
        os.environ['PATH'] = old
print('PASS: five binary checks, fixture IPA/metadata/checksum, wrong architecture/platform, missing file and tool timeout')
