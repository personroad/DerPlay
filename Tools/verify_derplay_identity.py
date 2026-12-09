#!/usr/bin/env python3
import argparse, json, plistlib, struct
from pathlib import Path
root=Path(__file__).resolve().parents[1]
bundle='com.personroad.derplay'
app=plistlib.loads((root/'App/Info.plist').read_bytes()); widget=plistlib.loads((root/'ProjectionWidget/Info.plist').read_bytes())
assert app['CFBundleDisplayName']==app['CFBundleName']==widget['CFBundleDisplayName']=='DerPlay'
assert app['CFBundleURLTypes'][0]['CFBundleURLSchemes']==['derplay']
assert app['CFBundleURLTypes'][0]['CFBundleURLName']==bundle
proj=(root/'TDSCarKit.xcodeproj/project.pbxproj').read_text(); assert proj.count(f'PRODUCT_BUNDLE_IDENTIFIER = "{bundle}"')==2; assert proj.count(f'PRODUCT_BUNDLE_IDENTIFIER = "{bundle}.ProjectionWidget"')==2
assert 'url.scheme?.lowercased() == "derplay"' in (root/'App/ReceiverViewController.swift').read_text()
assert 'https://api.github.com/repos/personroad/DerPlay/releases/latest' in (root/'App/AppReleaseService.swift').read_text()
assert 'product="DerPlay"' in (root/'Tools/make_ios_update.py').read_text()
icons=root/'App/Assets.xcassets/AppIcon.appiconset'
for f in json.loads((icons/'Contents.json').read_text())['images']:
 if 'filename' in f:
  b=(icons/f['filename']).read_bytes(); assert b[:8]==b'\x89PNG\r\n\x1a\n'; assert struct.unpack('>II',b[16:24])==(1024,1024)
assert (root/'LICENSE').is_file() and (root/'THIRD_PARTY_NOTICES.txt').is_file()
print('PASS: clean identity, URL scheme, update channel, icon, and license checks')
p=argparse.ArgumentParser();p.add_argument('--built-app',type=Path);a=p.parse_args()
if a.built_app:
 main=plistlib.loads((a.built_app/'Info.plist').read_bytes());ext=plistlib.loads((a.built_app/'PlugIns/ProjectionWidget.appex/Info.plist').read_bytes())
 assert main['CFBundleIdentifier']==bundle and ext['CFBundleIdentifier']==bundle+'.ProjectionWidget'
 for k in ['CFBundleDisplayName','CFBundleShortVersionString','CFBundleVersion']: assert main[k]==ext[k]==app[k]
 print('PASS: built app and widget identity/version')
