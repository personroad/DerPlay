#!/usr/bin/env python3
"""Run a build without swallowing its status; print periodic host/process snapshots."""
import argparse
import datetime
import os
import subprocess
import sys
import threading
import time


def sample(pid, started):
    print(f'[build-heartbeat] {datetime.datetime.now(datetime.timezone.utc).isoformat()} elapsed={time.monotonic()-started:.0f}s pid={pid}', flush=True)
    try:
        result = subprocess.run(['ps', '-axo', 'pid,ppid,%cpu,rss,etime,comm'], capture_output=True, text=True, timeout=5, check=True)
        lines = result.stdout.splitlines()
        for line in lines[1:]:
            if any(name in line for name in ('swift-frontend', 'swift-driver', 'swiftc', 'xcodebuild', 'XCBBuildService', 'clang')):
                print('[build-process]', line, flush=True)
    except (OSError, subprocess.SubprocessError) as exc:
        print(f'[build-heartbeat] process sampling unavailable: {exc}', flush=True)
    for cmd in (['df','-h','.'], ['vm_stat'] if sys.platform == 'darwin' else ['free','-m']):
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=5, check=True)
            print('[build-resource]', result.stdout.rstrip(), flush=True)
        except (OSError, subprocess.SubprocessError) as exc:
            print(f'[build-heartbeat] resource sampling unavailable: {exc}', flush=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--interval', type=float, default=30)
    p.add_argument('command', nargs=argparse.REMAINDER)
    args = p.parse_args()
    cmd = args.command[1:] if args.command[:1] == ['--'] else args.command
    if not cmd or args.interval <= 0:
        p.error('command and positive interval required')
    started = time.monotonic()
    child = subprocess.Popen(cmd)
    stop = threading.Event()
    def watch():
        while not stop.wait(args.interval):
            sample(child.pid, started)
    thread = threading.Thread(target=watch, daemon=True)
    thread.start()
    try:
        status = child.wait()
    except BaseException:
        if child.poll() is None:
            child.terminate()
        raise
    finally:
        stop.set()
        thread.join(timeout=16)
    print(f'[build-heartbeat] finished elapsed={time.monotonic()-started:.1f}s status={status}', flush=True)
    return status if status >= 0 else 128 - status

if __name__ == '__main__':
    sys.exit(main())
