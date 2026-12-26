#!/usr/bin/env python3
"""Test actual App-local AppEnum declarations and exhaustive live-state adaptation.

The Linux fixture substitutes only the Apple metadata protocol and label types;
real AppIntents metadata export remains the Xcode product build gate.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'App/DerPlay/Application/AppDelegate.swift').read_text()
assert 'extension AutomotiveEasyConnAdapter.ProjectionState: AppEnum' not in source
assert 'extension AutomotiveEasyConnAdapter.SourceState: AppEnum' not in source
assert 'ReturnsValue<DerPlayCarPlayIntentState>' in source
assert 'ReturnsValue<DerPlayAutomotiveIntentState>' in source
assert 'DerPlayCarPlayIntentState(SceneDelegate.currentReceiver?.carPlayAutomationState ?? .stopped)' in source
assert 'DerPlayAutomotiveIntentState(SceneDelegate.currentReceiver?.automotiveAutomationState ?? .disconnected)' in source
start = source.index('@available(iOS 16.0, *)\nenum DerPlayAutomotiveIntentState')
end = source.index('@available(iOS 16.0, *)\nstruct GetDerPlayCarPlayStateIntent', start)
actual = source[start:end]
for label in ('汽车亿连状态', '未连接', '连接中', '已协商', '正在发送视频', 'CarPlay 视频源状态', '未启动', '启动中', '已收到画面'):
    assert f'"{label}"' in actual
with tempfile.TemporaryDirectory() as temp:
    p = Path(temp)
    module_sources = sorted((ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn').glob('*.swift'))
    # Emit a real module so the tested conversion crosses the same module boundary.
    lib = p / 'libDerPlayAutomotiveEasyConn.a'
    subprocess.run(['swiftc', '-emit-library', '-static', '-emit-module', '-module-name', 'DerPlayAutomotiveEasyConn', '-emit-module-path', str(p/'DerPlayAutomotiveEasyConn.swiftmodule'), '-o', str(lib), *map(str, module_sources)], check=True)
    stub = '''import DerPlayAutomotiveEasyConn
protocol AppEnum: CaseIterable, Hashable, RawRepresentable where RawValue == String {}
typealias TypeDisplayRepresentation = String
typealias DisplayRepresentation = String
'''
    checks = '''
precondition(DerPlayAutomotiveIntentState.allCases.map(\\.rawValue) == AutomotiveEasyConnAdapter.ProjectionState.allCases.map(\\.rawValue))
precondition(DerPlayCarPlayIntentState.allCases.map(\\.rawValue) == AutomotiveEasyConnAdapter.SourceState.allCases.map(\\.rawValue))
for state in AutomotiveEasyConnAdapter.ProjectionState.allCases {
    precondition(DerPlayAutomotiveIntentState(state).rawValue == state.rawValue)
}
for state in AutomotiveEasyConnAdapter.SourceState.allCases {
    precondition(DerPlayCarPlayIntentState(state).rawValue == state.rawValue)
}
precondition(DerPlayAutomotiveIntentState.caseDisplayRepresentations.count == 4)
precondition(DerPlayCarPlayIntentState.caseDisplayRepresentations.count == 3)
print("PASS: all seven actual EasyConn states map one-to-one to App-owned shortcut values")
'''
    # Use the stand-in on every OS for a deterministic runtime mapping fixture;
    # the actual Xcode target performs the real AppIntents extraction.
    (p/'main.swift').write_text(stub + actual + checks)
    subprocess.run(['swiftc', '-I', temp, '-L', temp, '-lDerPlayAutomotiveEasyConn', str(p/'main.swift'), '-o', str(p/'test')], check=True)
    subprocess.run([str(p/'test')], check=True)
