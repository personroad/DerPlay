#!/usr/bin/env python3
"""Prepare and exercise host FFmpeg for the independent media gates only."""
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile


def run(*args, env=None):
    return subprocess.check_output([str(a) for a in args], text=True, env=env,
                                   stderr=subprocess.STDOUT)


def probe(env):
    ffmpeg = shutil.which('ffmpeg', path=env.get('PATH', ''))
    ffprobe = shutil.which('ffprobe', path=env.get('PATH', ''))
    if not ffmpeg or not ffprobe:
        raise RuntimeError('FFmpeg and ffprobe must both be available on PATH')
    for tool in (ffmpeg, ffprobe):
        print(f'{tool}: {run(tool, "-version", env=env).splitlines()[0]}', flush=True)
    with tempfile.TemporaryDirectory() as temp:
        sample = Path(temp) / 'probe.h264'
        # Match the real relay fixture: generate H.264 with libx264, decode,
        # and check frame hashes. An executable/version check alone is insufficient.
        run(ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=64x48:rate=30',
            '-frames:v', '3', '-c:v', 'libx264', '-threads', '1', '-profile:v', 'baseline',
            '-f', 'h264', sample, env=env)
        meta = json.loads(run(ffprobe, '-v', 'error', '-select_streams', 'v:0',
                              '-show_entries', 'stream=codec_name,width,height',
                              '-of', 'json', sample, env=env))['streams']
        if len(meta) != 1 or meta[0] != {'codec_name': 'h264', 'width': 64, 'height': 48}:
            raise RuntimeError(f'Unexpected H.264 probe metadata: {meta}')
        hashes = run(ffmpeg, '-v', 'error', '-threads', '1', '-i', sample,
                     '-f', 'framemd5', '-', env=env)
        if len([line for line in hashes.splitlines() if line and not line.startswith('#')]) != 3:
            raise RuntimeError('FFmpeg did not decode all three probe frames')
    print('PASS: real libx264 encode, ffprobe metadata and 3 decoded frame hashes', flush=True)
    return ffmpeg, ffprobe


def prepare(env, host=None):
    env = dict(env)
    host = host or platform.system()
    try:
        tools = probe(env)
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        print(f'Existing media tools failed verification: {exc}', flush=True)
        if isinstance(exc, subprocess.CalledProcessError):
            print(exc.output, flush=True)
        if host != 'Darwin':
            raise
        brew = shutil.which('brew', path=env.get('PATH', ''))
        if not brew:
            raise RuntimeError('Homebrew is required to prepare FFmpeg on this macOS runner') from exc
        env.update(HOMEBREW_NO_AUTO_UPDATE='1', HOMEBREW_NO_INSTALL_CLEANUP='1')
        prefix = Path(run(brew, '--prefix', env=env).strip())
        # Use the native runner's Homebrew prefix (Intel or Apple Silicon).
        # Prefer the formula directory even when PATH omitted it.
        formula_bin = prefix / 'opt' / 'ffmpeg' / 'bin'
        env['PATH'] = os.pathsep.join((str(formula_bin), str(prefix / 'bin'), env.get('PATH', '')))
        try:
            tools = probe(env)
        except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
            print(f'Homebrew media tools need preparation: {exc}', flush=True)
            if isinstance(exc, subprocess.CalledProcessError):
                print(exc.output, flush=True)
            installed = any(line.split()[0] == 'ffmpeg' for line in
                            run(brew, 'list', '--versions', env=env).splitlines() if line.strip())
            action = 'reinstall' if installed else 'install'
            print(f'Homebrew {action} ffmpeg', flush=True)
            subprocess.run([brew, action, 'ffmpeg'], env=env, check=True)
            tools = probe(env)  # Never turn an installation or capability failure into a pass.
    # GitHub Actions steps have separate processes. Export verified tool locations
    # to the following test step; a shell-local PATH alone does not suffice.
    github_path = env.get('GITHUB_PATH')
    if github_path:
        directories = list(dict.fromkeys(str(Path(tool).parent) for tool in tools))
        with open(github_path, 'a', encoding='utf-8') as path_file:
            for directory in reversed(directories):
                path_file.write(directory + '\n')
        print(f'Published verified tool paths: {directories}', flush=True)
    return tools


if __name__ == '__main__':
    prepare(os.environ)
