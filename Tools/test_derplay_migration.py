#!/usr/bin/env python3
"""Regression: retired cross-install migration must not return."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
assert not (root / 'App/DerPlay/Adapters/DerPlayMigration.swift').exists()
for path in (root / 'App').rglob('*.swift'):
    source = path.read_text()
    assert 'DerPlayMigration' not in source, path
    assert 'migrationPicker' not in source, path
assert 'DerPlayMigration.swift' not in (root / 'DerPlay.xcodeproj/project.pbxproj').read_text()
print('PASS: retired migration implementation, UI, launch hook and project reference absent')
