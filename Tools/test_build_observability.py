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
# Full bundled build and full delivery use the same content-addressed cache.
full = workflow.split('  native-link-candidate:\n', 1)[1].split('  native-provider-revision-cycle:\n', 1)[0]
delivery = workflow.split('  candidate-ipa-delivery:\n', 1)[1].split('  candidate-quick-delivery:\n', 1)[0]
for job in (full, delivery, quick):
    assert 'path: build/compilation-cas\n' in job
    assert 'derplay-cas-v1-${{ runner.arch }}-${{ steps.cache-identity.outputs.key }}-${{ github.sha }}' in job
    assert 'xcrun --sdk iphoneos --show-sdk-build-version' in job
    assert 'xcodebuild -version' in job and 'xcrun swiftc --version' in job
    assert 'derplay-cas-v1-${{ runner.arch }}-${{ steps.cache-identity.outputs.key }}-\n' in job
    assert 'uname -m; sw_vers;' in job
assert full.count("if: ${{ matrix.mode == 'bundled' }}") >= 2
assert "DERPLAY_COMPILATION_CACHE_DIR: ${{ matrix.mode == 'bundled' && format('{0}/build/compilation-cas', github.workspace) || '' }}" in full
assert 'DERPLAY_COMPILATION_CACHE_DIR: ${{ github.workspace }}/build/compilation-cas' in delivery
assert 'DERPLAY_COMPILATION_CACHE_DIR: ${{ github.workspace }}/build/compilation-cas' in quick
assert 'build_native_link_candidate.sh bundled build/delivery-bundled' in delivery
assert workflow.count('DERPLAY_COMPILATION_CACHE_DIR:') == 3
assert workflow.count('path: build/compilation-cas') == 3
script=(root/'Tools/build_native_link_candidate.sh').read_text()
assert 'Cache must be outside fresh evidence directory' in script
assert '-showBuildTimingSummary' in script and 'COMPILATION_CACHE_ENABLE_CACHING=YES' in script
assert '-derivedDataPath "$out/derived"' in script
print('PASS: heartbeat success/failure propagation and source-level CAS/DerivedData separation; actual Apple cache behavior remains untested')
