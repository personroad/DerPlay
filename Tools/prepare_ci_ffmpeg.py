#!/usr/bin/env python3
"""Prepare verified, architecture-appropriate FFmpeg tools for media CI gates.

Intel macOS uses Evermeet's version-pinned, GPG-signed static FFmpeg 9.1
binaries. Apple Silicon uses Homebrew bottles only (never source builds).
Every path is followed by a real libx264 encode + ffprobe + decode smoke test.
"""
import json
import os
from pathlib import Path, PurePosixPath
import platform
import shutil
import subprocess
import tempfile
import zipfile

FFMPEG_VERSION = '9.1'
EVERMEET_BASE = 'https://evermeet.cx/ffmpeg'
EVERMEET_KEY_URL = f'{EVERMEET_BASE}/0x1A660874.asc'
EVERMEET_PRIMARY_FINGERPRINT = '20F6EA3E0CFD6B4C53447A73476C4B611A660874'


def run(*args, env=None):
    return subprocess.check_output([str(a) for a in args], text=True, env=env,
                                   stderr=subprocess.STDOUT)


def download_file(url, destination):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([
        'curl', '--fail', '--location', '--silent', '--show-error',
        '--retry', '3', '--retry-delay', '2', '--connect-timeout', '20',
        '--max-time', '180', '--output', str(destination), url,
    ], check=True)
    if not destination.is_file() or destination.stat().st_size == 0:
        raise RuntimeError(f'Empty download: {url}')
    print(f'Downloaded {url} ({destination.stat().st_size} bytes)', flush=True)


def valid_signature_pairs(status_output):
    pairs = []
    for line in status_output.splitlines():
        marker = '[GNUPG:] VALIDSIG '
        if line.startswith(marker):
            fields = line[len(marker):].split()
            if fields:
                signer = fields[0].upper()
                primary = fields[-1].upper() if len(fields) >= 10 else signer
                pairs.append((signer, primary))
    return pairs


def verify_openpgp_signature(archive, signature, public_key, home):
    """Verify a detached signature and pin its primary signing-key fingerprint."""
    gpg = shutil.which('gpg')
    if not gpg:
        raise RuntimeError('gpg is required to verify the pinned Intel FFmpeg archives')
    home = Path(home)
    home.mkdir(parents=True, exist_ok=True)
    home.chmod(0o700)

    listing = subprocess.check_output([
        gpg, '--batch', '--homedir', str(home), '--with-colons', '--show-keys', str(public_key)
    ], text=True, stderr=subprocess.STDOUT)
    fingerprints = [line.split(':')[9].upper() for line in listing.splitlines()
                    if line.startswith('fpr:') and len(line.split(':')) > 9]
    if EVERMEET_PRIMARY_FINGERPRINT not in fingerprints:
        raise RuntimeError(f'Unexpected Evermeet signing key fingerprint: {fingerprints}')

    subprocess.run([gpg, '--batch', '--homedir', str(home), '--import', str(public_key)],
                   check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    verified = subprocess.run([
        gpg, '--batch', '--homedir', str(home), '--status-fd', '1',
        '--verify', str(signature), str(archive),
    ], check=True, capture_output=True, text=True)
    valid = valid_signature_pairs(verified.stdout)
    if not any(EVERMEET_PRIMARY_FINGERPRINT in pair for pair in valid):
        raise RuntimeError(f'Valid signature from pinned Evermeet key not found: {valid}')
    print(f'PASS GPG signature: {Path(archive).name} signed by pinned Evermeet key', flush=True)


def extract_single_binary(archive, binary_name, destination):
    """Extract exactly one named executable without trusting archive paths."""
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive) as bundle:
        matches = [item for item in bundle.infolist()
                   if not item.is_dir() and PurePosixPath(item.filename).name == binary_name]
        if len(matches) != 1:
            raise RuntimeError(f'{Path(archive).name}: expected one {binary_name}, found {len(matches)}')
        payload = bundle.read(matches[0])
    if not payload.startswith(b'\xcf\xfa\xed\xfe') and not payload.startswith(b'\xfe\xed\xfa\xcf'):
        # Also accept FAT Mach-O (CAFEBABE) binaries.
        if not (payload.startswith(b'\xca\xfe\xba\xbe') or payload.startswith(b'\xbe\xba\xfe\xca')):
            raise RuntimeError(f'{binary_name} is not a Mach-O executable')
    destination.write_bytes(payload)
    destination.chmod(0o755)
    return destination


def verify_macho_arch(binary, architecture):
    lipo = shutil.which('lipo')
    if not lipo:
        xcrun = shutil.which('xcrun')
        if not xcrun:
            raise RuntimeError('lipo/xcrun is required to verify downloaded FFmpeg architecture')
        lipo = [xcrun, 'lipo']
    else:
        lipo = [lipo]
    # Apple's lipo consumes trailing operands of -verify_arch as architecture names.
    # Put the input first; preserve the architecture check and show actual slices.
    slices = run(*lipo, str(binary), '-archs').strip().split()
    print(f'Mach-O slices {binary}: {slices}', flush=True)
    if architecture not in slices:
        raise RuntimeError(f'Mach-O architecture {architecture} missing from {binary}: {slices}')
    try:
        run(*lipo, str(binary), '-verify_arch', architecture)
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(f'lipo verification failed for {binary}: {exc.output}') from exc
    print(f'PASS Mach-O architecture {architecture}: {binary}', flush=True)


def install_intel_static(env):
    """Install the pinned static x86_64 build; no Homebrew compilation involved."""
    root = Path(env.get('RUNNER_TEMP') or tempfile.gettempdir()) / f'derplay-ffmpeg-{FFMPEG_VERSION}-intel'
    bin_dir = root / 'bin'
    work = root / 'downloads'
    root.mkdir(parents=True, exist_ok=True)
    work.mkdir(parents=True, exist_ok=True)
    key = work / 'evermeet-signing-key.asc'
    download_file(EVERMEET_KEY_URL, key)

    outputs = []
    with tempfile.TemporaryDirectory(prefix='derplay-evermeet-gpg-') as gpg_home:
        for name in ('ffmpeg', 'ffprobe'):
            archive = work / f'{name}-{FFMPEG_VERSION}.zip'
            signature = work / f'{name}-{FFMPEG_VERSION}.zip.sig'
            base = 'https://evermeet.cx/ffmpeg' if name == 'ffmpeg' else 'https://evermeet.cx/ffprobe'
            download_file(f'{base}/{name}-{FFMPEG_VERSION}.zip', archive)
            download_file(f'{base}/{name}-{FFMPEG_VERSION}.zip.sig', signature)
            verify_openpgp_signature(archive, signature, key, gpg_home)
            binary = extract_single_binary(archive, name, bin_dir / name)
            verify_macho_arch(binary, 'x86_64')
            outputs.append(str(binary))

    env['PATH'] = os.pathsep.join((str(bin_dir), env.get('PATH', '')))
    print(f'Installed pinned static Intel FFmpeg {FFMPEG_VERSION} in {bin_dir}', flush=True)
    return tuple(outputs)


def install_apple_silicon_bottles(env):
    """Use Homebrew binary bottles only on Apple Silicon; prohibit source builds."""
    brew = shutil.which('brew', path=env.get('PATH', ''))
    if not brew:
        raise RuntimeError('Homebrew is required on Apple Silicon to prepare FFmpeg')
    env.update(HOMEBREW_NO_AUTO_UPDATE='1', HOMEBREW_NO_INSTALL_CLEANUP='1')
    prefix = Path(run(brew, '--prefix', env=env).strip())
    formula_bin = prefix / 'opt' / 'ffmpeg' / 'bin'
    env['PATH'] = os.pathsep.join((str(formula_bin), str(prefix / 'bin'), env.get('PATH', '')))
    try:
        return probe(env)
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        print(f'Apple Silicon FFmpeg bottle needs preparation: {exc}', flush=True)
        if isinstance(exc, subprocess.CalledProcessError):
            print(exc.output, flush=True)
        installed = any(line.split()[0] == 'ffmpeg' for line in
                        run(brew, 'list', '--versions', env=env).splitlines() if line.strip())
        action = 'reinstall' if installed else 'install'
        # --force-bottle is intentional: never compile FFmpeg or its dependencies from source.
        command = [brew, action, '--force-bottle', 'ffmpeg']
        print('Running bottle-only Homebrew command: ' + ' '.join(command), flush=True)
        subprocess.run(command, env=env, check=True)
        return probe(env)


def probe(env):
    ffmpeg = shutil.which('ffmpeg', path=env.get('PATH', ''))
    ffprobe = shutil.which('ffprobe', path=env.get('PATH', ''))
    if not ffmpeg or not ffprobe:
        raise RuntimeError('FFmpeg and ffprobe must both be available on PATH')
    for tool in (ffmpeg, ffprobe):
        if platform.system() == 'Darwin':
            verify_macho_arch(tool, platform.machine())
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
                     '-map', '0:v:0', '-fps_mode', 'passthrough', '-f', 'framemd5', '-', env=env)
        if len([line for line in hashes.splitlines() if line and not line.startswith('#')]) != 3:
            raise RuntimeError('FFmpeg did not decode all three probe frames')
    print('PASS: real libx264 encode, ffprobe metadata and 3 decoded frame hashes (fps_mode passthrough)', flush=True)
    return ffmpeg, ffprobe


def prepare(env, host=None, machine=None):
    env = dict(env)
    host = host or platform.system()
    machine = machine or platform.machine()
    if host == 'Darwin' and machine == 'x86_64' and env.get('RUNNER_TEMP'):
        cached_bin = Path(env['RUNNER_TEMP']) / f'derplay-ffmpeg-{FFMPEG_VERSION}-intel' / 'bin'
        if cached_bin.is_dir():
            env['PATH'] = os.pathsep.join((str(cached_bin), env.get('PATH', '')))
            print(f'Checking cached pinned Intel FFmpeg tools in {cached_bin}', flush=True)
    try:
        tools = probe(env)
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        print(f'Existing media tools failed verification: {exc}', flush=True)
        if isinstance(exc, subprocess.CalledProcessError):
            print(exc.output, flush=True)
        if host != 'Darwin':
            raise
        if machine == 'x86_64':
            tools = install_intel_static(env)
            tools = probe(env)
        elif machine == 'arm64':
            tools = install_apple_silicon_bottles(env)
            # install_apple_silicon_bottles has already performed the real smoke test.
        else:
            raise RuntimeError(f'Unsupported macOS architecture for FFmpeg CI: {machine}') from exc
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
