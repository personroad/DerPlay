#!/usr/bin/env python3
"""Offline tests for the pinned, architecture-aware media-tool preparation."""
import os
from pathlib import Path
import subprocess
import tempfile
from unittest.mock import patch
import zipfile
import prepare_ci_ffmpeg as media


def test_signature_parser():
    primary = media.EVERMEET_PRIMARY_FINGERPRINT
    output = (
        '[GNUPG:] GOODSIG 1A660874 Test Signer\n'
        f'[GNUPG:] VALIDSIG {"A" * 40} 2026-11-20 1 0 4 0 1 10 00 {primary}\n'
    )
    assert media.valid_signature_pairs(output) == [('A' * 40, primary)]
    assert media.valid_signature_pairs('[GNUPG:] BADSIG 1A660874 nope\n') == []
    print('PASS GPG VALIDSIG parser pins primary key fingerprint')


def test_safe_zip_extract():
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / 'ffmpeg.zip'
        binary = Path(tmp) / 'bin' / 'ffmpeg'
        with zipfile.ZipFile(archive, 'w') as zf:
            zf.writestr('nested/ffmpeg', b'\xcf\xfa\xed\xfe' + b'fixture')
            zf.writestr('../escape', b'not extracted')
        result = media.extract_single_binary(archive, 'ffmpeg', binary)
        assert result == binary and binary.read_bytes().startswith(b'\xcf\xfa\xed\xfe')
        assert os.access(binary, os.X_OK)
        assert not (Path(tmp) / 'escape').exists()
        bad = Path(tmp) / 'bad.zip'
        with zipfile.ZipFile(bad, 'w') as zf:
            zf.writestr('ffmpeg', b'not-mach-o')
        try:
            media.extract_single_binary(bad, 'ffmpeg', Path(tmp) / 'bad-bin')
        except RuntimeError:
            pass
        else:
            raise AssertionError('non-Mach-O archive entry was accepted')
    print('PASS safe single-binary ZIP extraction and Mach-O header check')


def test_lipo_input_first_and_wrong_arch():
    # Model the documented Apple lipo parser: input before -verify_arch.
    with patch.object(media.shutil, 'which', return_value='/usr/bin/lipo'), \
         patch.object(media, 'run', side_effect=['x86_64\n', '']) as command:
        media.verify_macho_arch('/fixture/bin/ffmpeg', 'x86_64')
        assert command.call_args_list[0].args == ('/usr/bin/lipo', '/fixture/bin/ffmpeg', '-archs')
        assert command.call_args_list[1].args == ('/usr/bin/lipo', '/fixture/bin/ffmpeg', '-verify_arch', 'x86_64')
    with patch.object(media.shutil, 'which', return_value='/usr/bin/lipo'), \
         patch.object(media, 'run', return_value='arm64\n') as command:
        try:
            media.verify_macho_arch('/fixture/bin/ffmpeg', 'x86_64')
        except RuntimeError as exc:
            assert 'missing' in str(exc)
        else:
            raise AssertionError('wrong architecture accepted')
        command.assert_called_once()
    with patch.object(media.shutil, 'which', return_value='/usr/bin/lipo'), \
         patch.object(media, 'run', side_effect=['x86_64\n', subprocess.CalledProcessError(1, 'lipo', output='fixture rejection')]):
        try:
            media.verify_macho_arch('/fixture/bin/ffmpeg', 'x86_64')
        except RuntimeError as exc:
            assert 'fixture rejection' in str(exc)
        else:
            raise AssertionError('failed verification accepted')
    print('PASS input-first Apple lipo invocation, actual slices and fail-closed rejection')


def test_intel_install_plan():
    with tempfile.TemporaryDirectory() as tmp:
        env = {'RUNNER_TEMP': tmp, 'PATH': '/usr/bin'}
        downloads, signatures, architectures = [], [], []

        def fake_download(url, destination):
            downloads.append(url)
            Path(destination).parent.mkdir(parents=True, exist_ok=True)
            Path(destination).write_bytes(b'fixture')

        def fake_verify(archive, signature, key, home):
            signatures.append((Path(archive).name, Path(signature).name, Path(key).name))

        def fake_extract(archive, name, destination):
            Path(destination).parent.mkdir(parents=True, exist_ok=True)
            Path(destination).write_bytes(b'\xcf\xfa\xed\xfe' + name.encode())
            Path(destination).chmod(0o755)
            return Path(destination)

        with patch.object(media, 'download_file', side_effect=fake_download), \
             patch.object(media, 'verify_openpgp_signature', side_effect=fake_verify), \
             patch.object(media, 'extract_single_binary', side_effect=fake_extract), \
             patch.object(media, 'verify_macho_arch', side_effect=lambda path, arch: architectures.append((Path(path).name, arch))):
            tools = media.install_intel_static(env)

        assert len(downloads) == 5
        assert downloads[0] == media.EVERMEET_KEY_URL
        assert 'https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip' in downloads
        assert 'https://evermeet.cx/ffmpeg/ffmpeg-9.1.zip.sig' in downloads
        assert 'https://evermeet.cx/ffprobe/ffprobe-9.1.zip' in downloads
        assert 'https://evermeet.cx/ffprobe/ffprobe-9.1.zip.sig' in downloads
        assert len(signatures) == 2 and len(architectures) == 2
        assert all(arch == 'x86_64' for _, arch in architectures)
        assert all(Path(tool).is_file() for tool in tools)
        assert env['PATH'].startswith(str(Path(tmp) / 'derplay-ffmpeg-9.1-intel' / 'bin'))
    print('PASS Intel installer pins version, verifies both signatures, checks x86_64 and exports PATH')


def test_prepare_architecture_routing():
    with patch.object(media, 'probe', side_effect=[RuntimeError('missing'), ('/intel/ffmpeg', '/intel/ffprobe')]), \
         patch.object(media, 'install_intel_static', return_value=('/intel/ffmpeg', '/intel/ffprobe')) as intel, \
         patch.object(media, 'install_apple_silicon_bottles') as arm:
        assert media.prepare({'PATH': '/bin'}, 'Darwin', 'x86_64') == ('/intel/ffmpeg', '/intel/ffprobe')
        intel.assert_called_once()
        arm.assert_not_called()

    with patch.object(media, 'probe', side_effect=[RuntimeError('missing')]), \
         patch.object(media, 'install_intel_static') as intel, \
         patch.object(media, 'install_apple_silicon_bottles', return_value=('/arm/ffmpeg', '/arm/ffprobe')) as arm:
        assert media.prepare({'PATH': '/bin'}, 'Darwin', 'arm64') == ('/arm/ffmpeg', '/arm/ffprobe')
        arm.assert_called_once()
        intel.assert_not_called()

    with patch.object(media, 'probe', side_effect=RuntimeError('missing')), \
         patch.object(media, 'install_intel_static') as intel, \
         patch.object(media, 'install_apple_silicon_bottles') as arm:
        try:
            media.prepare({'PATH': '/bin'}, 'Darwin', 'i386')
        except RuntimeError as exc:
            assert 'Unsupported macOS architecture' in str(exc)
        else:
            raise AssertionError('unsupported macOS architecture was accepted')
        intel.assert_not_called()
        arm.assert_not_called()
    print('PASS Intel and Apple Silicon route to separate preparation paths; unsupported arch fails closed')


def test_arm_bottle_only():
    with tempfile.TemporaryDirectory() as tmp:
        env = {'PATH': '/host/bin', 'RUNNER_TEMP': tmp}
        with patch.object(media.shutil, 'which', return_value='/host/bin/brew'), \
             patch.object(media, 'run', side_effect=['/opt/homebrew\n', '']), \
             patch.object(media, 'probe', side_effect=[RuntimeError('missing'), ('/opt/homebrew/opt/ffmpeg/bin/ffmpeg', '/opt/homebrew/opt/ffmpeg/bin/ffprobe')]), \
             patch.object(media.subprocess, 'run') as install:
            tools = media.install_apple_silicon_bottles(env)
            assert tools[0].endswith('/ffmpeg')
            install.assert_called_once()
            command = install.call_args.args[0]
            assert command == ['/host/bin/brew', 'install', '--force-bottle', 'ffmpeg']
            assert install.call_args.kwargs['check'] is True
            assert env['HOMEBREW_NO_AUTO_UPDATE'] == '1'
    print('PASS Apple Silicon Homebrew is bottle-only; source compilation is prohibited')


def test_existing_tools_and_path_export():
    with tempfile.TemporaryDirectory() as tmp:
        pathfile = Path(tmp) / 'github-path'
        env = {'PATH': '/host/bin', 'GITHUB_PATH': str(pathfile)}
        with patch.object(media, 'probe', return_value=('/existing/bin/ffmpeg', '/existing/bin/ffprobe')), \
             patch.object(media, 'install_intel_static') as intel, \
             patch.object(media, 'install_apple_silicon_bottles') as arm:
            assert media.prepare(env, 'Darwin', 'x86_64') == ('/existing/bin/ffmpeg', '/existing/bin/ffprobe')
            intel.assert_not_called()
            arm.assert_not_called()
            assert pathfile.read_text().splitlines() == ['/existing/bin']
    print('PASS already verified tools are reused without installation; GITHUB_PATH exported')


def test_cached_intel_path():
    with tempfile.TemporaryDirectory() as tmp:
        pathfile = Path(tmp) / 'github-path'
        cached_bin = Path(tmp) / f'derplay-ffmpeg-{media.FFMPEG_VERSION}-intel' / 'bin'
        cached_bin.mkdir(parents=True)
        (cached_bin / 'ffmpeg').write_text('cached fixture')
        (cached_bin / 'ffprobe').write_text('cached fixture')
        env = {'PATH': '/host/bin', 'RUNNER_TEMP': tmp, 'GITHUB_PATH': str(pathfile)}
        seen = []
        def cached_probe(probe_env):
            seen.append(probe_env['PATH'])
            assert probe_env['PATH'].startswith(str(cached_bin))
            return (str(cached_bin / 'ffmpeg'), str(cached_bin / 'ffprobe'))
        with patch.object(media, 'probe', side_effect=cached_probe), \
             patch.object(media, 'install_intel_static') as intel:
            assert media.prepare(env, 'Darwin', 'x86_64') == (str(cached_bin / 'ffmpeg'), str(cached_bin / 'ffprobe'))
            intel.assert_not_called()
        assert pathfile.read_text().splitlines() == [str(cached_bin)]
    print('PASS pinned Intel cache is probed and reused before any download')


workflow = (Path(__file__).resolve().parents[1] / '.github/workflows/ios-build.yml').read_text()
mac_job = workflow.split('  build:\n', 1)[1].split('  summary:\n', 1)[0]
assert mac_job.count('Tools/prepare_ci_ffmpeg.py') == 1
assert mac_job.index('Tools/prepare_ci_ffmpeg.py') < mac_job.index('Tools/test_video_media_pipeline.py') < mac_job.index('Tools/test_recovery20_carlife_video.py')
assert mac_job.count('Tools/test_video_media_pipeline.py') == 1 and mac_job.count('Tools/test_recovery20_carlife_video.py') == 1
assert 'Checkpoint media regression logs' in mac_job
assert 'verify_ci256_results.py' in mac_job
print('PASS unified Mac workflow prepares FFmpeg once and runs both required media gates')
# Both frame-hash paths and the tool probe use modern output-scoped passthrough.
for name in ('test_video_media_pipeline.py','test_coremedia_direct_buffer.py','prepare_ci_ffmpeg.py'):
    source=(Path(__file__).resolve().parent/name).read_text()
    assert "'-vsync'" not in source and "'-fps_mode'" in source and "'passthrough'" in source,name
print('PASS current FFmpeg frame-sync options in both media paths and preflight')

test_signature_parser()
test_lipo_input_first_and_wrong_arch()
test_safe_zip_extract()
test_intel_install_plan()
test_prepare_architecture_routing()
test_arm_bottle_only()
test_existing_tools_and_path_export()
test_cached_intel_path()
print('PASS all FFmpeg CI preparation policy tests')
