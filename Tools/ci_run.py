#!/usr/bin/env python3
"""POSIX CI stage: streaming logs, heartbeat, finite timeout and process-group cleanup."""
import argparse, datetime, os, pathlib, signal, subprocess, sys, threading, time


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--name', required=True)
    p.add_argument('--log', required=True, type=pathlib.Path)
    p.add_argument('--timeout', required=True, type=float)
    p.add_argument('--heartbeat', default=30, type=float)
    p.add_argument('command', nargs=argparse.REMAINDER)
    a = p.parse_args()
    command = a.command[1:] if a.command[:1] == ['--'] else a.command
    if not command or min(a.timeout, a.heartbeat) <= 0:
        p.error('positive timeout and heartbeat and command required')
    a.log.parent.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    lock = threading.Lock()
    with a.log.open('wb') as log:
        def emit(data):
            if isinstance(data, str): data = (data + '\n').encode('utf-8')
            with lock:
                log.write(data); log.flush()
                sys.stdout.buffer.write(data); sys.stdout.buffer.flush()
        emit(f'[开始/START] {a.name} UTC={datetime.datetime.now(datetime.timezone.utc).isoformat()} timeout={a.timeout:g}s')
        try:
            child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     env={**os.environ, 'PYTHONUNBUFFERED':'1'}, start_new_session=True)
        except OSError as exc:
            emit(f'[失败/FAIL] {a.name}: {exc}'); return 127
        def forward():
            # read1 also forwards partial lines; a silent child never blocks the timer.
            while True:
                data = child.stdout.read1(65536)
                if not data: break
                emit(data)
        reader = threading.Thread(target=forward, daemon=True); reader.start()
        interrupted = []
        def handle(sig, _frame): interrupted.append(sig)
        old = {s: signal.signal(s, handle) for s in (signal.SIGTERM, signal.SIGINT)}
        def kill_group(sig):
            try: os.killpg(child.pid, sig)
            except ProcessLookupError: pass
        next_beat = a.heartbeat
        rc = 1
        try:
            while True:
                elapsed = time.monotonic() - start
                if interrupted or elapsed >= a.timeout:
                    rc = 128 + interrupted[0] if interrupted else 124
                    emit(f'[中断/CANCEL] {a.name} signal={interrupted[0]}' if interrupted else f'[超时/TIMEOUT] {a.name} elapsed={elapsed:.1f}s')
                    kill_group(signal.SIGTERM)
                    # Give descendants a bounded grace period even if the leader exits first.
                    until = time.monotonic()+3
                    while time.monotonic()<until:
                        child.poll()
                        try: os.killpg(child.pid,0)
                        except ProcessLookupError: break
                        time.sleep(.1)
                    kill_group(signal.SIGKILL); child.wait(timeout=5); break
                status = child.poll()
                if status is not None and not reader.is_alive():
                    rc = status if status>=0 else 128-status; break
                if elapsed >= next_beat:
                    emit(f'[运行中/HEARTBEAT] {a.name} elapsed={elapsed:.0f}s pid={child.pid}')
                    next_beat += a.heartbeat
                time.sleep(.1)
        finally:
            if child.poll() is None:
                kill_group(signal.SIGKILL); child.wait(timeout=5)
            reader.join(timeout=5)
            for s, previous in old.items(): signal.signal(s, previous)
        emit(f'[结束/END] {a.name} exit={rc} elapsed={time.monotonic()-start:.1f}s UTC={datetime.datetime.now(datetime.timezone.utc).isoformat()}')
        return rc

if __name__ == '__main__': sys.exit(main())
