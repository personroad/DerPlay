#!/usr/bin/env python3
"""Synthetic register tests only; no physical performance evidence."""
import copy
import hashlib
import tempfile
import unittest
from pathlib import Path
from device_performance269 import template, summarize, CONFIG, METRICS

class RegisterTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        evidence = b"synthetic fixture, not device data"
        (self.root / "fixture.txt").write_bytes(evidence)
        self.item = dict(value=12, method="fixture only", evidence="fixture.txt", sha256=hashlib.sha256(evidence).hexdigest())
        self.data = template()

    def populate(self, index=0):
        p = self.data['pairs'][index]; cfg = {k: "fixture" for k in CONFIG}; cfg.update(warmup_s=10, duration_s=60)
        p['config'] = cfg
        for run in p['runs'].values():
            run['config'] = dict(cfg); run['metrics']['first_frame_ms'] = dict(self.item)
        return p

    def test_empty(self):
        r = summarize(self.data, self.root)
        self.assertEqual(len(r['rows']), 4*len(METRICS)); self.assertEqual(r['metrics_with_pairs'], 0)
        self.assertTrue(all(x['build261_median'] is None for x in r['rows']))

    def test_pairs_and_zero(self):
        for i in range(3):
            p = self.populate(i); p['runs']['268']['metrics']['first_frame_ms']['value'] = i
        r = summarize(self.data, self.root); row = r['rows'][0]
        self.assertEqual((row['paired_trials'], row['build268_median'], row['paired_delta_median']), (3, 1, -11))
        self.assertEqual(r['device_acceptance'], 'not-determined')

    def test_unpaired(self):
        p = self.populate(); p['runs']['268']['metrics']['first_frame_ms'] = template()['pairs'][0]['runs']['268']['metrics']['first_frame_ms']
        self.assertEqual(summarize(self.data, self.root)['metrics_with_pairs'], 0)

    def test_invalid(self):
        for key, value in [('sha256','a'*64), ('evidence','../missing'), ('value',float('nan')), ('value',-1), ('method',None)]:
            with self.subTest(key=key, value=value):
                self.data = template(); p = self.populate(); p['runs']['268']['metrics']['first_frame_ms'][key] = value
                with self.assertRaises(ValueError): summarize(self.data, self.root)

    def test_mismatch_config_method_commit(self):
        for field in ('config','method','commit'):
            self.data = template(); p = self.populate(); run = p['runs']['268']
            if field == 'config': run['config']['resolution'] = 'other'
            elif field == 'method': run['metrics']['first_frame_ms']['method'] = 'other'
            else: run['commit'] = 'wrong'
            with self.assertRaises(ValueError): summarize(self.data, self.root)

    def test_cross_trial_mismatch(self):
        self.populate(0); p = self.populate(1)
        p["config"]["resolution"] = "different"
        for run in p["runs"].values(): run["config"] = dict(p["config"])
        with self.assertRaises(ValueError): summarize(self.data, self.root)

    def test_duplicate(self):
        self.data['pairs'].append(copy.deepcopy(self.data['pairs'][0]))
        with self.assertRaises(ValueError): summarize(self.data, self.root)

if __name__ == '__main__': unittest.main(verbosity=2)
