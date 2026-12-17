#!/usr/bin/env python3
"""Check heartbeat status propagation and CI cache isolation without Xcode."""
import pathlib, subprocess, sys
root=pathlib.Path(__file__).resolve().parents[1]
monitor=root/'Tools/monitor_xcode_build.py'
for status in (0,7):
    result=subprocess.run([sys.executable,str(monitor),'--interval','0.05','--',sys.executable,'-c',f'import time;time.sleep(0.25);raise SystemExit({status})'],capture_output=True,text=True)
    assert result.returncode==status,(result.returncode,result.stdout,result.stderr)
    assert '[build-heartbeat]' in result.stdout and 'pid=' in result.stdout and f'status={status}' in result.stdout
workflow=(root/'.github/workflows/ios-build.yml').read_text()
quick=workflow.split('  candidate-quick-delivery:\n',1)[1]
assert 'path: build/compilation-cas' in quick
assert 'derplay-cas-v1-${{ runner.arch }}-${{ steps.cache-identity.outputs.key }}-${{ github.sha }}' in quick
assert 'xcrun --sdk iphoneos --show-sdk-build-version' in quick
assert 'build_native_link_candidate.sh bundled build/quick-bundled' in quick
assert 'DERPLAY_COMPILATION_CACHE_DIR:' not in workflow.split('  candidate-quick-delivery:\n',1)[0]
script=(root/'Tools/build_native_link_candidate.sh').read_text()
assert 'Cache must be outside fresh evidence directory' in script
assert '-showBuildTimingSummary' in script and 'COMPILATION_CACHE_ENABLE_CACHING=YES' in script
assert '-derivedDataPath "$out/derived"' in script
print('PASS: heartbeat success/failure propagation and source-level CAS/DerivedData separation; actual Apple cache behavior remains untested')
