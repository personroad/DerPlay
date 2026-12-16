#!/usr/bin/env python3
"""Read actual generated PBX graphs, not text-only assertions or an Apple build."""
import hashlib
import plistlib
import subprocess
import tempfile
from prepare_carwithin_native_unit import stage
from pathlib import Path
from native_link_membership import SHARED_SWIFT, ENGINE_HELPERS, ENTRY_NAMES
from carwithin_source_unit import load_engine_sources

root = Path(__file__).resolve().parents[1]
manifest = load_engine_sources(root)
legacy = root / 'TDSCarKit.xcodeproj/project.pbxproj'
legacy_hash = hashlib.sha256(legacy.read_bytes()).hexdigest()
provider = set(manifest['providerSources'])
entry = {p for p in manifest['hostAdapters'] if Path(p).name in ENTRY_NAMES}
local_adapter = set(manifest['hostAdapters']) - entry
private_helpers = {'Sources/TDSCarKitCore/' + p for p in ENGINE_HELPERS}
private_helpers |= {p.relative_to(root).as_posix() for p in (root / 'Sources/TDSCarKitCore/Vendor/BigInt').rglob('*.swift')}
shared = set(SHARED_SWIFT) | {p.relative_to(root).as_posix() for p in (root / 'Sources/CTDSCarKitCrypto').glob('*.c')}
imports = 'Native/CarWithinSharedImports.swift'
for mode, suffix in [('bundled','NativeCandidate'), ('absent','NativeAbsent')]:
    subprocess.run(['python3', str(root/'Tools/generate_project.py'), '--native-link', mode],check=True)
    project = root/f'TDSCarKit-{suffix}.xcodeproj/project.pbxproj'
    plist = plistlib.loads(subprocess.check_output(['plutil','-convert','xml1','-o','-',str(project)]))
    obj = plist['objects']
    project_obj = obj[plist['rootObject']]
    targets = {obj[t]['name']: obj[t] for t in project_obj['targets']}
    assert set(targets) == {'TDSCarKit','ProjectionWidget','DerPlayNativeBoundary'} | ({'CarWithinNativeUnit'} if mode == 'bundled' else set())
    def phase(target,kind):
        return [obj[p] for p in target['buildPhases'] if obj[p]['isa'] == kind]
    def source_paths(target):
        return {obj[obj[b]['fileRef']]['path'] for p in phase(target,'PBXSourcesBuildPhase') for b in p['files']}
    def linked_files(target):
        return {obj[obj[b]['fileRef']]['path'] for p in phase(target,'PBXFrameworksBuildPhase') for b in p['files'] if 'fileRef' in obj[b]}
    def products(target):
        return {obj[p]['productName'] for p in target.get('packageProductDependencies',[])}
    def dependencies(target):
        return {obj[obj[d]['target']]['name'] for d in target['dependencies']}
    def config(target):
        return [obj[c]['buildSettings'] for c in obj[target['buildConfigurationList']]['buildConfigurations']]
    app, boundary = targets['TDSCarKit'],targets['DerPlayNativeBoundary']
    app_src, shared_src = source_paths(app),source_paths(boundary)
    assert shared_src == shared and not shared_src & app_src
    assert not (provider | entry | private_helpers) & app_src
    assert {'App/NativeReceiver.swift','App/DerPlay/Adapters/ReceiverAppHost.swift','App/DerPlay/Adapters/ReceiverBMSProvider.swift','Sources/TDSCarKitCore/BMSDL.swift'} <= app_src
    assert 'DerPlayCore' in products(app) and 'DerPlayCore' not in products(boundary)
    assert 'DerPlayCarWithinTransport' not in products(app) | products(boundary)
    assert products(boundary)=={'DerPlayIntegrationContracts'}
    assert all(c['MACH_O_TYPE']=='mh_dylib' for c in config(boundary))
    assert 'DerPlayNativeBoundary.framework' in linked_files(app)
    embeds = {obj[obj[b]['fileRef']]['path'] for p in phase(app,'PBXCopyFilesBuildPhase') if p['dstSubfolderSpec']=='10' for b in p['files']}
    assert 'DerPlayNativeBoundary.framework' in embeds
    assert imports in app_src and 'DerPlayNativeBoundary' in dependencies(app)
    for c in config(app):
        flags=c['SWIFT_ACTIVE_COMPILATION_CONDITIONS'].split()
        assert 'DERPLAY_NATIVE_LINKED' in flags
        assert ('DERPLAY_NATIVE_ENGINE_PRESENT' in flags)==(mode=='bundled')
        assert ('DERPLAY_EXCLUDE_LOCAL_ENGINE' in flags)==(mode=='absent')
    if mode=='bundled':
        engine=targets['CarWithinNativeUnit']; engine_src=source_paths(engine)
        assert engine_src == provider|entry|private_helpers|{imports}
        assert not engine_src & shared_src and engine_src & app_src=={imports}
        assert local_adapter <= app_src
        assert products(engine)=={'DerPlayIntegrationContracts','DerPlayCarWithinTransport'}
        assert 'DerPlayNativeBoundary' in dependencies(engine) and 'CarWithinNativeUnit' in dependencies(app)
        assert 'DerPlayNativeBoundary.framework' in linked_files(engine)
        assert 'CarWithinNativeUnit.framework' in linked_files(app) and 'CarWithinNativeUnit.framework' in embeds
        assert all(c['MACH_O_TYPE']=='mh_dylib' for c in config(engine))
        with tempfile.TemporaryDirectory() as work:
            staged = stage(Path(work), root)
            assert set(staged['sourceFiles']) == engine_src
            assert set(staged['sharedNativeFiles']) == {p for p in shared_src if p.endswith('.swift')}
            assert set(staged['nativeCryptoFiles']) & shared_src == {p for p in shared_src if p.endswith('.c')}
        print(f'PASS bundled: {len(engine_src)-1} actual engine implementation/entry/helper Swift files; {len(shared_src)} single-owner native sources; {len(app_src)-1} App sources; external staged product membership agrees')
    else:
        assert not local_adapter & app_src
        assert 'CarWithinNativeUnit.framework' not in linked_files(app)|embeds
        assert all(obj[p]['relativePath']!='Modules/DerPlayCarWithinTransport' for p in project_obj['packageReferences'])
        print('PASS absent: provider, provider transport and host factory omitted from the actual target graph; shared native types, Core, BMS and App retained')
    assert hashlib.sha256(legacy.read_bytes()).hexdigest()==legacy_hash
print('PASS: candidate generation leaves the production source-linked project unchanged (not a native Xcode compile)')
