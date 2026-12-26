#!/usr/bin/env python3
"""Bound an Apple tool invocation, preserving its stdout and reporting progress on stderr."""
import os
import signal
import subprocess
import sys
import time


def main():
    if len(sys.argv) < 4 or not sys.argv[1].isdigit() or int(sys.argv[1]) <= 0:
        print('Usage: run_timed_command.py seconds label command [args...]', file=sys.stderr)
        return 2
    limit, label, command = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
    start = time.monotonic()
    def log(message):
        print(f'[simulator] {label}: {message} (elapsed={time.monotonic()-start:.1f}s)', file=sys.stderr, flush=True)
    log(f'START timeout={limit}s')
    try:
        proc = subprocess.Popen(command, start_new_session=True)
    except OSError as exc:
        log(f'FAILED to start: {exc}')
        return 127
    def kill_group():
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        proc.wait()
    def interrupted(signum, _frame):
        log(f'INTERRUPTED signal={signum}')
        kill_group()
        raise SystemExit(128 + signum)
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, interrupted)
    while True:
        remaining = limit - (time.monotonic() - start)
        if remaining <= 0:
            log('TIMEOUT; terminating command process group')
            kill_group()
            return 124
        try:
            code = proc.wait(timeout=min(15, remaining))
        except subprocess.TimeoutExpired:
            if time.monotonic() - start < limit:
                log('RUNNING')
            continue
        log(f'FINISHED exit={code}')
        return code if code >= 0 else 128 - code


if __name__ == '__main__':
    sys.exit(main())
