#!/usr/bin/env python3
"""Verify pinned upstream resources and every literal Rust include in the integrated crates."""
import hashlib, json, pathlib, re
root=pathlib.Path(__file__).resolve().parents[1]/'App/Protocols/CarLink/Native/ProtocolSources'
manifest=json.loads((root/'ResourceProvenance.json').read_text())
resources={}
for entry in manifest['resources']:
    p=(root/entry['local_path']).resolve()
    assert root in p.parents and p.is_file() and p not in resources, entry['local_path']
    data=p.read_bytes()
    assert len(data)==entry['bytes'] and hashlib.sha256(data).hexdigest()==entry['sha256'], p
    resources[p]=entry
# Resolve the two forms used by all current include! calls; reject unknown expressions,
# rather than treating an unsupported expression as a passing resource check.
count=0
for p in sorted(root.parent.rglob('*.rs')):
    s=p.read_text(); crate=next(d for d in p.parents if (d/'Cargo.toml').is_file())
    direct=list(re.finditer(r'include_(?:str|bytes)!\s*\(\s*"([^"\n]+)"\s*\)',s))
    joined=list(re.finditer(r'include_(?:str|bytes)!\s*\(\s*concat!\s*\(\s*env!\("CARGO_MANIFEST_DIR"\)\s*,\s*"([^"\n]+)"\s*\)\s*\)',s))
    assert len(direct)+len(joined)==len(re.findall(r'include_(?:str|bytes)!\s*\(',s)), f'Unverified include expression: {p}'
    for m in direct+joined:
        target=((p.parent/m[1]) if m in direct else (crate/m[1].lstrip('/'))).resolve()
        assert target in resources, f'Unpinned/missing include {p}: {target}'
        count+=1
# Runtime test-vector reads (paths derived by the existing test code).
for name in ('avc-baseline-640x480.hex','avc-high-1920x1080.hex','hevc-main-1920x1080.hex','plugins/provider-relay.json','plugins/topics/valid.json','plugins/topics/invalid.json'):
    assert (root/'test-fixtures/vectors'/name).resolve() in resources, name
for p in root.rglob('*.rs'):
    s=p.read_text(); assert '../../kotlin/' not in s and '../../spec/vectors' not in s, p
assert count==14, f'Expected 14 current include references; found {count}. Review additions explicitly.'
print(f'PASS: {len(resources)} pinned resource/license files; {count} Rust include references; 6 runtime test vectors; original Kotlin/spec paths removed')
