#!/usr/bin/env python3
"""POSIX CI stage: independent deadline, local evidence, bounded console relay."""
import argparse
import datetime
import json
import math
import os
import pathlib
import re
import select
import signal
import subprocess
import sys
import threading
import time


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def process_tree(root=None):
    """Snapshot current descendants and process group, without command arguments.

    ps CPU is a platform-dependent estimate; RSS sums can count shared pages twice.
    A failed snapshot must not prevent termination of the original process group.
    """
    try:
        p = subprocess.run(['ps', '-axo', 'pid=,ppid=,pgid=,pcpu=,rss=,state=,comm='],
                           capture_output=True, text=True, timeout=1, check=True, env={**os.environ, "LC_ALL":"C"})
        rows = []
        for line in p.stdout.splitlines():
            fields = line.split(None, 6)
            if len(fields) != 7:
                continue
            pid, ppid, pgid, cpu, rss, state, name = fields
            rows.append(dict(pid=int(pid), ppid=int(ppid), pgid=int(pgid),
                             cpu_percent=float(cpu), rss_kib=int(rss), state=state,
                             name=pathlib.PurePath(name).name))
        if root is None:
            return rows
        owned = {root}
        while True:
            expanded = owned | {r['pid'] for r in rows if r['ppid'] in owned or r['pgid'] == root}
            if expanded == owned:
                break
            owned = expanded
        return [r for r in rows if r['pid'] in owned]
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


def terminate(pid, sig):
    try:
        os.kill(pid, sig)
    except ProcessLookupError:
        pass


def terminate_group(pid, sig):
    try:
        os.killpg(pid, sig)
    except ProcessLookupError:
        pass


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--name', required=True)
    p.add_argument('--log', required=True, type=pathlib.Path)
    p.add_argument('--timeout', required=True, type=float)
    p.add_argument('--heartbeat', default=30, type=float)
    p.add_argument('command', nargs=argparse.REMAINDER)
    a = p.parse_args()
    command = a.command[1:] if a.command[:1] == ['--'] else a.command
    if not command or not all(math.isfinite(v) and v > 0 for v in (a.timeout, a.heartbeat)):
        p.error('positive timeout and heartbeat and command required')
    a.log.parent.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    deadline = start + a.timeout
    stopped = threading.Event()
    finished = threading.Event()
    cleanup_done = threading.Event()
    reader_done = threading.Event()
    reader_cancel = threading.Event()
    reader_errors = []
    write_lock = threading.Lock()
    interrupted = []
    termination = []
    termination_tree = []
    # Tail the real local log from an independent process. No compiler output
    # is dropped to make room in an in-memory console queue. The relay can lag
    # or be terminated without blocking local capture or the watchdog.
    a.log.write_bytes(b'')
    relay = subprocess.Popen([sys.executable, '-u', '-c',
        """import os,select,sys,time
with open(sys.argv[1], 'rb') as log:
    while True:
        data=log.read(65536)
        if data:
            sys.stdout.buffer.write(data);sys.stdout.buffer.flush()
        elif select.select([0],[],[],.05)[0]:
            if not os.read(0,1):
                # Parent closes only after all log writes have completed.
                data=log.read()
                if data: sys.stdout.buffer.write(data);sys.stdout.buffer.flush()
                break
""", str(a.log)], stdin=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
    # Opened/truncated above, before starting the tailer.
    console_incomplete = False
    last_output = start
    phase = 'startup'
    child = None
    old = {s: signal.signal(s, lambda sig, _: (interrupted.append(sig), stopped.set()))
           for s in (signal.SIGTERM, signal.SIGINT)}
    status_path = a.log.with_suffix(a.log.suffix + '.status.json')
    metrics_path = a.log.with_suffix(a.log.suffix + '.processes.jsonl')
    final_rc = 1

    def watchdog():
        # No file, console, or logging lock is acquired here. Independent of
        # local log writing/ps and of the main reader's progress.
        while not finished.is_set():
            remaining = deadline - time.monotonic()
            if stopped.is_set() or remaining <= 0:
                break
            finished.wait(min(.05, remaining))
        if finished.is_set():
            return
        termination.append(128 + interrupted[0] if interrupted else 124)
        if child is not None:
            # Capture escaped groups while their parent is still identifiable.
            tree = process_tree(child.pid) or []
            termination_tree.extend(tree)
            escaped = [r['pid'] for r in tree if r['pgid'] != child.pid]
            for pid in reversed(escaped):
                terminate(pid, signal.SIGTERM)
            terminate_group(child.pid, signal.SIGTERM)
            until = time.monotonic() + 1.5
            while time.monotonic() < until:
                child.poll()
                time.sleep(.05)
            # One bounded process-table read, not one blocking command per PID.
            current = {r['pid']: r for r in process_tree() or []}
            for before in tree:
                pid = before['pid']
                after = current.get(pid)
                if pid in escaped and after and (after['pgid'], after['name']) == (before['pgid'], before['name']):
                    terminate(pid, signal.SIGKILL)
            terminate_group(child.pid, signal.SIGKILL)
        cleanup_done.set()
        # Disk failure or a wedged main thread must not extend the deadline forever.
        if not finished.wait(6):
            terminate(relay.pid, signal.SIGKILL)
            os._exit(termination[0])

    def emit(log, data):
        if isinstance(data, str):
            data = (data + '\n').encode('utf-8')
        with write_lock:
            log.write(data)
            log.flush()

    def snapshot(log, metrics, label, rc=None):
        elapsed = time.monotonic() - start
        tree = process_tree(child.pid) if child is not None else []
        swift = sum('swift' in r['name'].lower() for r in tree or [])
        entry = dict(utc=utc(), stage=a.name, event=label, elapsed_s=round(elapsed, 2),
                     remaining_s=round(max(0, deadline-time.monotonic()), 2),
                     last_output_age_s=round(time.monotonic()-last_output, 2), phase=phase,
                     pid=child.pid if child else None, processes=tree, swift_processes=swift if tree is not None else None,
                     cpu_percent=sum(r['cpu_percent'] for r in tree) if tree is not None else None,
                     rss_kib=sum(r['rss_kib'] for r in tree) if tree is not None else None,
                     console_relay="independent", host_loadavg=list(os.getloadavg()),
                     pre_termination_processes=list(termination_tree) if rc is not None and termination else [], exit_code=rc)
        metrics.write(json.dumps(entry, ensure_ascii=False)+'\n'); metrics.flush()
        temp = status_path.with_suffix('.tmp')
        temp.write_text(json.dumps(entry, ensure_ascii=False, indent=2), encoding='utf-8')
        temp.replace(status_path)
        if label == 'heartbeat':
            emit(log, f'[运行中/HEARTBEAT] {a.name} elapsed={elapsed:.0f}s pid={entry["pid"]} swift={entry["swift_processes"]} cpu_percent={entry["cpu_percent"]} rss_kib={entry["rss_kib"]} last_output_age_s={entry["last_output_age_s"]} remaining_s={entry["remaining_s"]} phase={phase}')

    try:
        with a.log.open('ab') as log, metrics_path.open('w', encoding='utf-8') as metrics:
            emit(log, f'[开始/START] {a.name} UTC={utc()} timeout={a.timeout:g}s')
            try:
                child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                         env={**os.environ, 'PYTHONUNBUFFERED':'1'}, start_new_session=True)
            except OSError as exc:
                emit(log, f'[失败/FAIL] {a.name}: {exc}')
                return 127
            guard = threading.Thread(target=watchdog, daemon=True)
            guard.start()
            fd = child.stdout.fileno()
            os.set_blocking(fd, False)
            # Drain child output independently of ps snapshots and process-group
            # cleanup. In particular, do not abandon unread bytes at the deadline.
            def drain_child_output():
                nonlocal last_output, phase
                try:
                    with a.log.open('ab') as local_log:
                        while not reader_cancel.is_set():
                            if not select.select([fd], [], [], .05)[0]:
                                continue
                            try:
                                data = os.read(fd, 65536)
                            except BlockingIOError:
                                continue
                            if not data:
                                break
                            last_output = time.monotonic()
                            matches = re.findall(rb'(?m)^(SwiftCompile|SwiftEmitModule|EmitSwiftModule|SwiftExplicitDependencyGeneratePcm|CompileC|Ld|CodeSign|Copy|PhaseScriptExecution)\b', data)
                            if matches:
                                phase = matches[-1].decode('ascii')
                            emit(local_log, data)
                except (OSError, ValueError) as exc:
                    reader_errors.append(str(exc))
                finally:
                    reader_done.set()
            reader = threading.Thread(target=drain_child_output, daemon=True)
            reader.start()
            next_beat = start + a.heartbeat
            termination_reported = False
            drain_deadline = None
            while True:
                if termination:
                    final_rc = termination[0]
                    if not termination_reported:
                        emit(log, f'[中断/CANCEL] {a.name} signal={interrupted[0]}' if interrupted else f'[超时/TIMEOUT] {a.name} elapsed={time.monotonic()-start:.1f}s')
                        termination_reported = True
                        snapshot(log, metrics, 'termination', final_rc)
                    if cleanup_done.is_set():
                        if reader_done.is_set():
                            break
                        if drain_deadline is None:
                            drain_deadline = time.monotonic() + 1
                        if time.monotonic() >= drain_deadline:
                            reader_cancel.set()
                            if not reader_done.wait(.5):
                                emit(log, '[LOCAL] output drain did not terminate within bound')
                            reader_errors.append('EOF not observed after process cleanup; output may be incomplete')
                            break
                else:
                    status = child.poll()
                    if status is not None and reader_done.is_set() and not stopped.is_set():
                        final_rc = status if status >= 0 else 128-status
                        break
                    if time.monotonic() >= next_beat:
                        snapshot(log, metrics, 'heartbeat')
                        next_beat = time.monotonic() + a.heartbeat
                time.sleep(.03)
            if reader_errors:
                emit(log, '[LOCAL] capture incomplete: ' + '; '.join(reader_errors))
                if final_rc == 0:
                    final_rc = 1
            if child.poll() is None:
                terminate_group(child.pid, signal.SIGKILL)
                try:
                    child.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    pass
            snapshot(log, metrics, 'end', final_rc)
            emit(log, f'[结束/END] {a.name} exit={final_rc} elapsed={time.monotonic()-start:.1f}s UTC={utc()}')
            return final_rc
    finally:
        if child is not None and child.poll() is None:
            terminate_group(child.pid, signal.SIGKILL)
        finished.set()
        relay.stdin.close()
        try:
            relay.wait(timeout=2)
        except subprocess.TimeoutExpired:
            relay.kill(); relay.wait(timeout=1)
            console_incomplete = True
        if console_incomplete or relay.returncode != 0:
            # The local file is authoritative; a blocked console may miss its tail.
            with a.log.open('ab') as log:
                log.write(b'\n[CONSOLE] relay incomplete; use authoritative local log artifact\n')
        for s, previous in old.items():
            signal.signal(s, previous)


if __name__ == '__main__':
    sys.exit(main())
