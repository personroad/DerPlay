#!/usr/bin/env python3
"""Validate real directory relocation and exact named configuration extraction.
No Apple SDK or independent provider claim; no test is substituted for runtime.
"""
import hashlib, json, subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Architecture/Recovery36-Paths.json').read_text())
sha=lambda b:hashlib.sha256(b).hexdigest()
base=manifest['base']; old_commit=manifest['relocationCommit']
current_moves=json.loads((ROOT/'Architecture/Recovery37-Paths.json').read_text())['moves']
current=lambda path: next((m['to'] for m in current_moves if m['from']==path),path)
for record in manifest['moves']:
    assert not (ROOT/record['from']).exists(), record
    target=ROOT/current(record['to']); assert target.is_file(), record
    # If complete Git history is present, verify the exact prior relocation bytes.
    for commit,path in ((base,record['from']),(old_commit,record['to'])):
        data=subprocess.check_output(['git','show',f'{commit}:{path}'],cwd=ROOT)
        assert sha(data)==record['sha256'], record
    if record['to']!=manifest['profileExtraction']['source']:
        assert sha(target.read_bytes())==record['sha256'],record
profile=manifest['profileExtraction'];source=(ROOT/current(profile['source'])).read_text();named=(ROOT/current(profile['destination'])).read_text()
moto=named[named.index('    /// Initial CarPlay canvas.'):named.index('    var carWithinNamedPxcProfile:')]
tail=named[named.index('        if self == .zontes150D {'):named.rfind('\n}')]
generic=source[source.index('        if let definition = derPlayDefinition {',source.index('    var pxcProfile:')):source.index('        return carWithinNamedPxcProfile\n',source.index('    var pxcProfile:'))]
assert sha(moto.encode())==profile['motoplayBlockSHA256']
assert sha(tail.encode())==profile['namedTailSHA256']
assert sha(generic.encode())==profile['genericBlockSHA256']
assert 'var carWithinNamedPxcProfile:' not in source and 'derPlayDefinition' not in named
assert 'if motoplayInitialCanvas != nil { return carWithinNamedPxcProfile }' in source
assert source.count('return carWithinNamedPxcProfile')==2
proj=(ROOT/'DerPlay.xcodeproj/project.pbxproj').read_text()
for path in [r['to'] for r in manifest['moves']]+[profile['destination']]:
    assert proj.count(f'path = "{current(path)}";')==1,path
print(f'PASS {len(manifest["moves"])} one-to-one source moves, preserved Git bytes, exact three profile blocks, one source reference per destination')
