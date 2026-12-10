#!/usr/bin/env python3
"""Offline regression of the upstream review signals (not a real upstream update)."""
import json
import pathlib
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as folder:
    root = pathlib.Path(folder)
    old, new = root / 'old', root / 'new'
    for base in (old, new):
        (base / 'App').mkdir(parents=True)
    source = '''func settings() { .page("Same") { oldPage() } }
func settings(value: Int) { .page("Same") { stablePage() } }
'''
    (old / 'App/Menu.swift').write_text(source)
    (new / 'App/Menu.swift').write_text(source.replace('oldPage()', 'newPage()'))
    (new / 'App/Dynamic.swift').write_text('import SwiftUI\nstruct Screen: View { var body: some View { NavigationLink(value: mode) { Text(label) } } }')
    (old / 'App/Removed.swift').write_text('func show() { present(page, animated: true) }')
    (old / 'App/Other.swift').write_text('let other = 1')
    (new / 'App/Other.swift').write_text('let other = 2')
    tool = pathlib.Path(__file__).with_name('audit_settings_delta.py')
    def run(a,b):
        return json.loads(subprocess.check_output([sys.executable, str(tool), str(a), str(b)]))
    same = run(old,old)
    assert not any(same[key] for key in ('added','removed','changed_containing_function','changed_settings_navigation_files'))
    delta = run(old,new)
    assert not delta['added'] and not delta['removed']
    assert len(delta['changed_containing_function']) == 1
    assert delta['changed_containing_function'][0]['count'] == 2
    assert {item['file']:item['status'] for item in delta['changed_settings_navigation_files']} == {
        'App/Menu.swift':'modified','App/Dynamic.swift':'added','App/Removed.swift':'removed'}
    current = root / 'current'; (current / 'App').mkdir(parents=True)
    (current / 'App/Menu.swift').write_text(source + '\n// local customization')
    (current / 'App/Dynamic.swift').write_bytes((new / 'App/Dynamic.swift').read_bytes())
    (old / 'App/Custom.swift').write_text('func detail() { row.onDetail = { page() } }')
    (new / 'App/Custom.swift').write_text('func detail() { row.onDetail = { nextPage() } }')
    (current / 'App/Custom.swift').write_bytes((old / 'App/Custom.swift').read_bytes())
    report = json.loads(subprocess.check_output([sys.executable, str(tool), str(old), str(new), '--current', str(current)]))
    assert {v['file']: v['alignment'] for v in report['current_file_alignment']} == {
        'App/Menu.swift':'diverged', 'App/Dynamic.swift':'matches_new', 'App/Removed.swift':'matches_new', 'App/Custom.swift':'matches_old'}
    assert report['repeated_upstream_titles'][0]['title'] == 'Same'
    assert report['repeated_upstream_titles'][0]['upstream'][0]['count'] == 2
    (current / 'App/Menu.swift').write_text('func settings() { .page("Same") { oldPage() } }')
    deficit = json.loads(subprocess.check_output([sys.executable, str(tool), str(old), str(new), '--current', str(current)]))['upstream_title_count_deficits']
    assert len(deficit) == 1 and deficit[0]['title'] == 'Same' and deficit[0]['upstream_count'] == 2 and deficit[0]['current_count'] == 1
    (current / 'App/Menu.swift').write_text('func settings() { .info("Same", "read only") }')
    kind_deficits = json.loads(subprocess.check_output([sys.executable, str(tool), str(old), str(new), '--current', str(current)]))['upstream_row_kind_count_deficits']
    assert any(v['type'] == 'page' and v['title'] == 'Same' and v['current_count'] == 0 for v in kind_deficits)
    print('PASS: identical title with different row kind remains a coverage deficit')
    print('PASS: partial duplicate title deficit evidence')
    print('PASS: current file alignment, custom detail handler change, repeated title locations')
    print('PASS: self comparison, overloaded duplicate title context, SwiftUI dynamic file, removed navigation, unrelated source ignored')
