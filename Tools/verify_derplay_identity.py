#!/usr/bin/env python3
import argparse, hashlib, json, plistlib, re, struct
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle='com.derplay.app'
app=plistlib.loads((root/'App/Info.plist').read_bytes()); widget=plistlib.loads((root/'ProjectionWidget/Info.plist').read_bytes())
assert app['CFBundleDisplayName']==app['CFBundleName']==widget['CFBundleDisplayName']=='DerPlay'
assert app['CFBundleURLTypes'][0]['CFBundleURLSchemes']==['derplay']
assert app['CFBundleURLTypes'][0]['CFBundleURLName']==bundle
proj=(root/'DerPlay.xcodeproj/project.pbxproj').read_text(); assert proj.count(f'PRODUCT_BUNDLE_IDENTIFIER = "{bundle}"')==2; assert proj.count(f'PRODUCT_BUNDLE_IDENTIFIER = "{bundle}.ProjectionWidget"')==2
assert 'url.scheme?.lowercased() == "derplay"' in (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'https://api.github.com/repos/personroad/DerPlay/releases/latest' in (root/'App/AppReleaseService.swift').read_text()
assert 'product="DerPlay"' in (root/'Tools/make_ios_update.py').read_text()
icons=root/'App/Assets.xcassets/AppIcon.appiconset'
for f in json.loads((icons/'Contents.json').read_text())['images']:
 if 'filename' in f:
  b=(icons/f['filename']).read_bytes(); assert b[:8]==b'\x89PNG\r\n\x1a\n'; assert struct.unpack('>II',b[16:24])==(1024,1024)
assert (root/'LICENSE').is_file() and (root/'THIRD_PARTY_NOTICES.txt').is_file()
# The deterministic project generator uses separate source phases for App and
# Widget. Verify shell sources are in the real App phase (not merely referenced).
def uid(name):
 return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def object_body(key, kind):
 matches=re.findall(r'^'+uid(key)+r' = \{ isa = '+kind+r';([^\n]*)\};$',proj,re.M)
 assert len(matches)==1, (key,kind)
 return matches[0]
def ids(body, property_name):
 match=re.search(r'\b'+property_name+r' = \(([^)]*)\);',body)
 assert match,property_name
 return [item.strip() for item in match[1].split(',') if item.strip()]
app_phases=ids(object_body('target','PBXNativeTarget'),'buildPhases')
assert uid('sources') in app_phases
app_sources=ids(object_body('sources','PBXSourcesBuildPhase'),'files')
widget_sources=ids(object_body('widget-sources','PBXSourcesBuildPhase'),'files')
shell_sources=sorted(f.relative_to(root).as_posix() for f in (root/'App/DerPlay').rglob('*.swift'))
assert shell_sources, 'Missing independent DerPlay shell'
registered=sorted(re.findall(r'isa = PBXFileReference;[^\n]*?path = "(App/DerPlay/[^"\n]+\.swift)";',proj))
assert registered==shell_sources, 'Missing, duplicate or stale independent shell file reference'
for name in shell_sources:
 refs=re.findall(r'^([A-F0-9]{24}) = \{ isa = PBXFileReference;[^\n]*?path = "'+re.escape(name)+r'";',proj,re.M)
 assert len(refs)==1,name
 builds=re.findall(r'^([A-F0-9]{24}) = \{ isa = PBXBuildFile; fileRef = '+refs[0]+r';',proj,re.M)
 assert len(builds)==1,name
 build=builds[0]
 assert app_sources.count(build)==1 and build not in widget_sources, name
print(f'PASS: {len(shell_sources)} independent shell sources in App target, none in Widget target')
print('PASS: clean identity, URL scheme, update channel, icon, and license checks')
p=argparse.ArgumentParser();p.add_argument('--built-app',type=Path);a=p.parse_args()
if a.built_app:
 main=plistlib.loads((a.built_app/'Info.plist').read_bytes());ext=plistlib.loads((a.built_app/'PlugIns/ProjectionWidget.appex/Info.plist').read_bytes())
 assert main['CFBundleIdentifier']==bundle and ext['CFBundleIdentifier']==bundle+'.ProjectionWidget'
 for k in ['CFBundleDisplayName','CFBundleShortVersionString','CFBundleVersion']: assert main[k]==ext[k]==app[k]
 print('PASS: built app and widget identity/version')
