#!/usr/bin/env python3
"""Test the actual release-tag/manifest/policy source and generated metadata without Apple CryptoKit.
The IPA and unsigned-app fixtures contain only test metadata; no actual Apple app or downloading is exercised.
"""
from pathlib import Path
import hashlib, importlib.util, json, os, plistlib, shutil, subprocess, tempfile, zipfile, re
ROOT=Path(__file__).resolve().parents[1]
app=plistlib.loads((ROOT/'App/Info.plist').read_bytes())
version=app['CFBundleShortVersionString']; build=int(app['CFBundleVersion'])
assert re.fullmatch(r'\d+\.\d+\.\d+',version) and build>0
proj=(ROOT/'DerPlay.xcodeproj/project.pbxproj').read_text()
for key,value in [('MARKETING_VERSION',version),('CURRENT_PROJECT_VERSION',str(build))]:
    assert re.findall(r'\b'+key+r' = "([^"]+)";',proj)==[value,value], (key,value)
source=(ROOT/'App/AppReleaseService.swift').read_text()
models=source[source.index('struct AppRelease:'):source.index('struct AppReleaseService {')]
policy=source[source.index('struct AppUpdatePolicy {'):]
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp); (t/'Model.swift').write_text('import Foundation\n'+models+policy)
    info=dict(app,MinimumOSVersion='16.4')
    with zipfile.ZipFile(t/'DerPlay.ipa','w') as z:z.writestr('Payload/DerPlay.app/Info.plist',plistlib.dumps(info))
    (t/'notes.md').write_text('Build test')
    subprocess.run(['python3',str(ROOT/'Tools/make_ios_update.py'),str(t/'DerPlay.ipa'),'--notes',str(t/'notes.md'),'--output',str(t/'ios-update.json')],check=True)
    meta=json.loads((t/'ios-update.json').read_text()); assert meta['releaseTag']==f'v{version}-build{build}' and meta['build']==build and meta['version']==version
    # Exercise the same packaging entry point used by both Apple build workflows.
    # On Linux only the Apple file-copy command is substituted; identity, zip,
    # archive membership, checksum and rejection logic are the production code.
    built=t/'DerPlay.app'; widget=built/'PlugIns/ProjectionWidget.appex'; widget.mkdir(parents=True)
    main=dict(info, CFBundleIdentifier='com.derplay.app', DerPlaySourceCommit="a"*40)
    ext=dict(info, CFBundleIdentifier='com.derplay.app.ProjectionWidget')
    (built/'Info.plist').write_bytes(plistlib.dumps(main))
    (built/'DerPlay').write_bytes(bytes.fromhex('cffaedfe')+b'fixture-not-real-mach-o')
    subprocess.run(['python3', str(ROOT/'Tools/verify_build_commit.py'), str(built/'Info.plist'), 'a'*40], check=True)
    assert subprocess.run(['python3', str(ROOT/'Tools/verify_build_commit.py'), str(built/'Info.plist'), 'b'*40], capture_output=True).returncode != 0
    (widget/'Info.plist').write_bytes(plistlib.dumps(ext))
    env=os.environ.copy()
    if not shutil.which('ditto'):
        shim=t/'bin'; shim.mkdir(); copy=shim/'ditto'
        copy.write_text('#!/bin/sh\nexec cp -R "$1" "$2"\n'); copy.chmod(0o755)
        env['PATH']=str(shim)+os.pathsep+env['PATH']
    package=['bash',str(ROOT/'Tools/package_unsigned_ipa.sh'),str(built),str(t/'unsigned'),'SHA256.txt']
    print('TEST FIXTURE ONLY: synthetic App/Widget metadata; following IPA is NOT an installable production build',flush=True)
    subprocess.run(package,env=env,check=True)
    name=f'DerPlay{version}bulid{build:03d}.ipa' if build >= 255 else f'DerPlay{build:03d}.ipa' if build >= 253 else f'{version}Build{build:03d}.ipa'; output=t/'unsigned'/name
    digest=hashlib.sha256(output.read_bytes()).hexdigest()
    assert (output.parent/'SHA256.txt').read_text().split()==[digest,name]
    spec=importlib.util.spec_from_file_location('deploy251',ROOT/'Tools/Windows/derplay_deploy.py')
    deploy=importlib.util.module_from_spec(spec);spec.loader.exec_module(deploy)
    deploy.verify_ipa(output, expected_commit='a'*40)
    try:
        deploy.verify_ipa(output, expected_commit='b'*40)
        raise AssertionError('wrong run accepted')
    except ValueError as exc:
        assert 'Git提交' in str(exc)
    with zipfile.ZipFile(output) as z:
        assert z.testzip() is None
        for path in ['Payload/DerPlay.app/Info.plist','Payload/DerPlay.app/PlugIns/ProjectionWidget.appex/Info.plist']:
            assert plistlib.loads(z.read(path))['CFBundleVersion']==str(build)
    assert subprocess.run(package,env=env,capture_output=True).returncode!=0
    assert hashlib.sha256(output.read_bytes()).hexdigest()==digest
    (widget/'Info.plist').write_bytes(plistlib.dumps(dict(ext,CFBundleVersion=str(build-1))))
    bad=package.copy(); bad[3]=str(t/'mismatch')
    assert subprocess.run(bad,env=env,capture_output=True).returncode!=0
    assert not list((t/'mismatch').glob('*.ipa'))
    print('PASS: numbered unsigned IPA fixture, checksum, no overwrite and widget mismatch rejection')
    (t/'Main.swift').write_text(r'''import Foundation
@main struct Main {
 static func main() throws {
    let base = try JSONDecoder().decode(IOSUpdateMetadata.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> AppRelease {
        .init(id: 1, tag_name: tag, name: nil, body: nil, published_at: nil, draft: draft, prerelease: prerelease,
              assets: [.init(id: 1, name: base.ipaName, size: base.size, browser_download_url: AppRelease.repository.appendingPathComponent("releases/download").appendingPathComponent(tag).appendingPathComponent(base.ipaName), digest: "sha256:"+base.sha256)], update: base)
    }
    let good = release(base.releaseTag)
    try base.validate(for: good)
    precondition(good.isStable && good.version == base.version && good.tagBuild == base.build)
    precondition(good.displayVersion == "\(base.version) Build\(String(format: "%03d", base.build))")
    precondition(good.matchesInstalled(version: base.version, build: base.build))
    precondition(!good.matchesInstalled(version: base.version, build: base.build-1))
    precondition(!good.matchesInstalled(version: "1.1.0", build: base.build))
    for tag in ["v0.0.1-build0","v0.0.1-build-1","v0.0.1-build045","v0.0.1-build","v0.0.1-build45-build46","v0.0.1-beta","v0.0.1-build99999999999999999999999999"] {
        precondition(!release(tag).isStable, tag)
    }
    for invalid in [release(base.releaseTag, draft:true),release(base.releaseTag, prerelease:true),release("v\(base.version)-build\(base.build+1)")] {
        do { try base.validate(for:invalid); fatalError("invalid release accepted") } catch ReleaseError.invalid {}
    }
    let mismatch = IOSUpdateMetadata(schemaVersion:1,product:base.product,platform:base.platform,version:base.version,build:base.build+1,minimumOSVersion:base.minimumOSVersion,releaseTag:base.releaseTag,ipaName:base.ipaName,size:base.size,sha256:base.sha256,notes:base.notes)
    do { try mismatch.validate(for:good); fatalError("mismatched build accepted") } catch ReleaseError.invalid {}
    let legacyTag = "v1.1.0"
    let legacy = release(legacyTag)
    let old = IOSUpdateMetadata(schemaVersion:1,product:base.product,platform:base.platform,version:"1.1.0",build:24,minimumOSVersion:base.minimumOSVersion,releaseTag:legacyTag,ipaName:base.ipaName,size:base.size,sha256:base.sha256,notes:base.notes)
    try old.validate(for:legacy)
    precondition(legacy.isStable && legacy.tagBuild == nil)
    let suite = "DerPlay.VersionFixture."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let policy = AppUpdatePolicy(defaults:defaults)
    precondition(policy.shouldOffer(good, installedBuild:base.build-1))
    precondition(!policy.shouldOffer(good, installedBuild:base.build))
    precondition(!policy.shouldOffer(good, installedBuild:base.build+1))
    policy.ignore(good); precondition(!policy.shouldOffer(good, installedBuild:base.build-1))
    print("PASS: actual tag parser, manifest binding, legacy tags, build ordering, installed badge and IPA metadata fixture")
 }
}
''')
    print('TEST FIXTURE: compile Swift release/version policy',flush=True)
    subprocess.run(['swiftc','-swift-version','5',str(t/'Model.swift'),str(t/'Main.swift'),str(ROOT/'Sources/DerPlayProtocolCore/Localization.swift'),'-o',str(t/'test')],check=True)
    print('TEST FIXTURE: execute Swift release/version policy',flush=True)
    subprocess.run([str(t/'test'),str(t/'ios-update.json')],check=True)
print(f'PASS: App and both Widget configurations {version} Build{build}')
