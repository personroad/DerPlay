#!/usr/bin/env python3
"""Additive portable regression selection; never replaces mandatory gates."""
import argparse, re, subprocess, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
GROUPS = {'ui': ['home_root_rotation','home_safe_area_preview','playback_glass_style'], 'carlife':['carlife_annexb_capacity','carlife_audio_negotiation'], 'browser':['browser_audio_negotiation','browser_touch_snapshot']}
def select(paths):
    chosen=set()
    for p in paths:
        if p.endswith('.md'): continue
        if p == 'App/DerPlay/UI/ReceiverViewController.swift': return list(GROUPS)
        if p.startswith('App/DerPlay/Views/'): chosen.add('ui')
        elif 'CarLife' in p: chosen.add('carlife')
        elif 'Browser' in p: chosen.add('browser')
        else: return list(GROUPS)
    return [g for g in GROUPS if g in chosen]
def groups(base):
    if not re.fullmatch('[0-9a-f]{40}',base or ''): return list(GROUPS)
    if subprocess.run(['git','merge-base','--is-ancestor',base,'HEAD'],cwd=ROOT).returncode: return list(GROUPS)
    if subprocess.check_output(['git','status','--porcelain'],cwd=ROOT): return list(GROUPS)
    return select(subprocess.check_output(['git','diff','--name-only','-z','--no-renames',base,'HEAD'],cwd=ROOT).decode().split('\0')[:-1])
def main():
    p=argparse.ArgumentParser(); p.add_argument('--base',default=''); p.add_argument('--out',type=Path,required=True); a=p.parse_args(); a.out.mkdir(parents=True,exist_ok=True); failed=False
    with (a.out/'timing.tsv').open('w') as report:
        report.write('gate\tseconds\texit_code\n')
        for g in groups(a.base):
            for name in GROUPS[g]:
                start=time.monotonic()
                with (a.out/(name+'.log')).open('w') as log:
                    try: rc=subprocess.run([sys.executable,str(ROOT/'Tools'/('test_'+name+'.py'))],cwd=ROOT,stdout=log,stderr=subprocess.STDOUT,timeout=180).returncode
                    except subprocess.TimeoutExpired: rc=124
                report.write(f'{name}\t{time.monotonic()-start:.2f}\t{rc}\n'); report.flush(); failed |= rc!=0
    return int(failed)
if __name__=='__main__': sys.exit(main())
