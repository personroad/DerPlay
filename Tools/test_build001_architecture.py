#!/usr/bin/env python3
"""Check the live local source build; no claim of Apple SDK compilation."""
import hashlib, pathlib, plistlib, re, subprocess, sys
root=pathlib.Path(__file__).resolve().parents[1]
assert {p.name for p in (root/'App/Protocols').iterdir() if p.is_dir()} == {'CarPlay','CarLink','CarLife','EasyConn'}
for p in ('Engines','Native','App/Protocols/CarPlay/Provider','Modules/DerPlayCarWithinTransport','ThirdParty/OpenCfMotoKit'):
    assert not (root/p).exists(), p
host=(root/'App/DerPlay/Adapters/ReceiverAppHost.swift').read_text()
assert 'ReceiverProjectionSource(CarPlayReceiverEngine(' in host and 'CarPlayInfoBuilder.build(configuration)' in host
assert 'CarWithinProviderEntry' not in host
subprocess.run([sys.executable,str(root/'Tools/generate_project.py')],check=True)
pbx=(root/'DerPlay.xcodeproj/project.pbxproj').read_text()
uid=lambda k:hashlib.sha1(k.encode()).hexdigest()[:24].upper()
phase=re.search(r'^'+uid('sources')+r' = \{[^\n]*?files = \((.*?)\);',pbx,re.M).group(1).split(',')
app=[p for p in (root/'App').rglob('*.swift') if not p.is_relative_to(root/'App/Protocols/EasyConn/Core')]
for p in app:
    name=p.relative_to(root).as_posix(); assert phase.count(uid('build:'+name))==1,name
assert 'XCRemoteSwiftPackageReference' not in pbx
assert 'relativePath = App/Protocols/EasyConn/Core;' in pbx
assert 'CarWithinProviderEntry' not in pbx and 'CarWithinInfoEntry' not in pbx
cargo=(root/'App/Protocols/CarLink/Native/Cargo.toml').read_text()
assert 'path = "ProtocolSources/oxp-clink"' in cargo and 'path = "ProtocolSources/oxp-core"' in cargo
assert 'git fetch' not in (root/'Tools/build_carlink_direct.sh').read_text() and 'git clone' not in (root/'Tools/build_carlink_direct.sh').read_text()
with (root/'App/Info.plist').open('rb') as f: info=plistlib.load(f)
assert info['CFBundleShortVersionString']=='0.9.9' and int(info['CFBundleVersion'])>=1
assert len(list((root/'LICENSES').glob('*source-license.txt')))==4
assert 'DerPlayEasyConnCore' in (root/'App/Protocols/EasyConn/Core/Package.swift').read_text()
print(f'PASS: four peer protocols; {len(app)} app Swift files each compiled once; direct CarPlay factory; local EasyConn and CarLink; integer build version and source licenses')
