#!/usr/bin/env python3
"""Test the actual release-tag/manifest/policy source and generated metadata without Apple CryptoKit.
The IPA fixture contains only a plist; this does not exercise real IPA packaging or downloading.
"""
from pathlib import Path
import json, plistlib, subprocess, tempfile, zipfile, re
ROOT=Path(__file__).resolve().parents[1]
app=plistlib.loads((ROOT/'App/Info.plist').read_bytes())
version=app['CFBundleShortVersionString']; build=int(app['CFBundleVersion'])
assert re.fullmatch(r'\d+\.\d+\.\d+',version) and build>0
proj=(ROOT/'TDSCarKit.xcodeproj/project.pbxproj').read_text()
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
    precondition(good.displayVersion == "\(base.version) Build\(base.build)")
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
    subprocess.run(['swiftc','-swift-version','5',str(t/'Model.swift'),str(t/'Main.swift'),str(ROOT/'Sources/TDSCarKitCore/Localization.swift'),'-o',str(t/'test')],check=True)
    subprocess.run([str(t/'test'),str(t/'ios-update.json')],check=True)
print(f'PASS: App and both Widget configurations {version} Build{build}')
