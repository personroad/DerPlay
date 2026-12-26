#!/usr/bin/env python3
import json,hashlib,subprocess
from pathlib import Path
r=Path(__file__).resolve().parents[1]
m=json.loads((r/'Architecture/Recovery37-Paths.json').read_text())
sha=lambda b: hashlib.sha256(b).hexdigest()
assert {p.name for p in (r/'App/Protocols').iterdir() if p.is_dir()}=={'CarPlay','CarLife','EasyConn','CarLink'}
assert not any((r/'App'/name).exists() for name in ['CarPlay','Extensions'])
assert not any('carwithin' in p.name.lower() for p in (r/'App').rglob('*') if p.is_dir())
proj=(r/'DerPlay.xcodeproj/project.pbxproj').read_text()
for x in m['moves']:
 a,b=x['from'],x['to'];assert not (r/a).exists() and (r/b).is_file()
 old=subprocess.check_output(['git','show',m['base']+':'+a],cwd=r)
 new=(r/b).read_bytes();assert sha(old)==x['sha256Before'] and sha(new)==x['sha256After']
 if a.endswith('.swift'):assert old==new and proj.count(f'path = "{b}";')==1
 else:
  assert old.replace(b'../.local',b'../../../.local')==new
  assert ((r/b).parent/'../../../.local/carlink-direct/output.xcconfig').resolve()==(r/'.local/carlink-direct/output.xcconfig').resolve()
  assert proj.count(f'path = {b};')==1
assert (r/'App/VehicleProfiles/EasyConnVehicleProfiles.swift').is_file()
print('PASS four peer protocols, shared vehicle profiles, 16 Swift byte-identical relocations, CarLink include and unique Xcode references')
