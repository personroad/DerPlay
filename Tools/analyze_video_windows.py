#!/usr/bin/env python3
"""Summarize existing video telemetry without treating sender writes as display FPS."""
import argparse
import json
import re
from collections import defaultdict
from pathlib import Path


def summarize(lines):
    groups = defaultdict(lambda: {'windows': 0, 'ingress_gap_max_ms': 0.0,
                                  'queue_peak': 0, 'local_writes': 0,
                                  'drops': {}, 'stage_max_ms': {}})
    for line in lines:
        match = re.search(r'DerPlay video (\S+) .*?\bwindow=(\d+(?:\.\d+)?)s\b', line)
        if not match:
            continue
        fields = dict(re.findall(r'\b(\w+)=([^\s]+)', line[match.start():]))
        if not {'ingressGapMaxMs', 'queuePeak', 'drops'} <= fields.keys():
            continue
        g = groups[match[1]]
        g['windows'] += 1
        g['ingress_gap_max_ms'] = max(g['ingress_gap_max_ms'], float(fields['ingressGapMaxMs']))
        g['queue_peak'] = max(g['queue_peak'], int(fields['queuePeak']))
        g['local_writes'] += int(fields.get('localWrites', 0))
        for key, value in fields.items():
            if key.endswith('MaxMs') and key != 'ingressGapMaxMs':
                g['stage_max_ms'][key] = max(g['stage_max_ms'].get(key, 0), float(value))
        if fields['drops'] != '0':
            for item in fields['drops'].split(','):
                reason, count = item.split(':')
                g['drops'][reason] = g['drops'].get(reason, 0) + int(count)
    return dict(groups)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log', type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(args.log.read_text(errors='replace').splitlines()), indent=2, sort_keys=True))
