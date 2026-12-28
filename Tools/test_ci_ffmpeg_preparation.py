#!/usr/bin/env python3
"""Verify the media dependency policy without installing packages on the host."""
import os
from pathlib import Path
import subprocess
import tempfile
from unittest.mock import patch
import prepare_ci_ffmpeg as media

TOOLS = ('/native/opt/ffmpeg/bin/ffmpeg', '/native/opt/ffmpeg/bin/ffprobe')
with tempfile.TemporaryDirectory() as tmp:
    pathfile = Path(tmp) / 'github-path'
    env = {'PATH': '/host/bin', 'GITHUB_PATH': str(pathfile)}
    with patch.object(media, 'probe', return_value=TOOLS), patch.object(media.subprocess, 'run') as install:
        assert media.prepare(env, 'Darwin') == TOOLS
        install.assert_not_called()
        assert pathfile.read_text().splitlines() == ['/native/opt/ffmpeg/bin']
    print('PASS existing working tools: no install; verified paths exported')
    for installed, action in [('', 'install'), ('ffmpeg 7.1\n', 'reinstall')]:
        with patch.object(media, 'probe', side_effect=[RuntimeError('missing'), RuntimeError('missing'), TOOLS]) as probe, \
             patch.object(media.shutil, 'which', return_value='/host/bin/brew'), \
             patch.object(media, 'run', side_effect=['/native\n', installed]), \
             patch.object(media.subprocess, 'run') as install:
            assert media.prepare(env, 'Darwin') == TOOLS
            install.assert_called_once()
            assert install.call_args.args[0] == ['/host/bin/brew', action, 'ffmpeg']
            assert install.call_args.kwargs['check']
            assert probe.call_args.args[0]['PATH'].startswith('/native/opt/ffmpeg/bin:/native/bin:')
        print(f'PASS missing/broken tools: {action} then mandatory probe')
    with patch.object(media, 'probe', side_effect=[RuntimeError('missing'), TOOLS]), \
         patch.object(media.shutil, 'which', return_value='/host/bin/brew'), \
         patch.object(media, 'run', return_value='/native\n'), patch.object(media.subprocess, 'run') as install:
        assert media.prepare(env, 'Darwin') == TOOLS
        install.assert_not_called()
    print('PASS installed tools outside PATH: recover without package install')
    for host, brew in [('Linux', None), ('Darwin', None), ('Darwin', '/host/bin/brew')]:
        pathfile.unlink(missing_ok=True)
        with patch.object(media, 'probe', side_effect=RuntimeError('missing')), \
             patch.object(media.shutil, 'which', return_value=brew), \
             patch.object(media, 'run', side_effect=['/native\n', '']), \
             patch.object(media.subprocess, 'run'):
            try:
                media.prepare(env, host)
            except RuntimeError:
                pass
            else:
                raise AssertionError('broken tools reported success')
            assert not pathfile.exists()
    print('PASS missing Homebrew/non-macOS/repeated probe failure: fail closed')
    with patch.object(media, 'probe', side_effect=RuntimeError('missing')), \
         patch.object(media.shutil, 'which', return_value='/host/bin/brew'), \
         patch.object(media, 'run', side_effect=['/native\n', '']), \
         patch.object(media.subprocess, 'run', side_effect=subprocess.CalledProcessError(1, 'brew')):
        try:
            media.prepare(env, 'Darwin')
        except subprocess.CalledProcessError:
            pass
        else:
            raise AssertionError('brew failure reported success')
        assert not pathfile.exists()
    print('PASS installation failure propagates')
workflow = (Path(__file__).resolve().parents[1] / '.github/workflows/ios-build.yml').read_text()
validation = workflow.split('  validation:\n', 1)[1].split('  full:\n', 1)[0]
assert validation.count('media_tools: true') == 2
for gate in ('build011-media', 'carlife-video-relay'):
    assert any(f'gate: {gate},' in line and 'media_tools: true' in line for line in validation.splitlines())
assert validation.index('Tools/prepare_ci_ffmpeg.py') < validation.index('独立门禁（版本IPA为测试夹具）')
assert 'if: ${{ matrix.media_tools == true }}' in validation
assert 'continue-on-error' not in validation and 'if: ${{ always() }}' in validation
print('PASS both media gates prepare dependencies before required tests; failure logs retained')
