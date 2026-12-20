"""Adversarial Q02 checks. No renderer, network or third-party modules needed."""
import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import campaign
import verify


class CampaignTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        cls.base = Path(cls.directory.name)
        campaign.controls(cls.base)
        cls.control = cls.base / 'a'
        cls.manifest = json.loads((cls.control / 'manifest.json').read_text())
        cls.events = [json.loads(line) for line in (cls.control / 'events.jsonl').read_text().splitlines()]

    @classmethod
    def tearDownClass(cls):
        cls.directory.cleanup()

    def test_offline_replay(self):
        first = verify.verify(self.control)
        self.assertEqual(first, verify.verify(self.base / 'b'))
        self.assertEqual(first['status'], 'pass')
        self.assertEqual(first['workflow_qualification'], 'unverified')
        for fault in ['cache', 'texture']:
            report = verify.verify(self.base / fault)
            self.assertEqual(report['status'], 'fail')
            self.assertNotIn('ratio', report['cases']['texture-copy'])
        delayed = verify.verify(self.base / 'delay')['cases']['texture-copy']
        self.assertEqual(delayed['timing'], 'fail')
        self.assertGreater(delayed['lower'], 2)

    def test_ratio_orientation_and_confidence(self):
        events = copy.deepcopy(self.events)
        for e in events:
            if e['product'] == 'macpoly':
                e['duration_ms'] *= 2
        verdict = verify.validate(self.manifest, events)
        case = verdict['cases']['texture-copy']
        self.assertEqual(case['ratio'], 2)
        self.assertEqual(case['lower'], 2)
        self.assertEqual(verdict['status'], 'fail')
        self.assertEqual(verify.decision([.8]*20)['tier'], 'stretch')
        self.assertEqual(verify.decision([.9]*20)['tier'], 'faster')
        self.assertEqual(verify.decision([1.0]*19)['timing'], 'unverified')
        self.assertEqual(verify.decision([.9, 1.1]*10)['timing'], 'unverified')

    def test_incomplete_reordered_or_mixed_evidence(self):
        self.assertEqual(verify.validate(self.manifest, self.events[:-1])['status'], 'unverified')
        with self.assertRaises(ValueError):
            verify.validate(self.manifest, list(reversed(self.events)))
        for key, value in [('case', 'wrong'), ('cache_hit', 'false'), ('duration_ms', -1),
                           ('duration_ms', float('nan')), ('manifest', 'stale')]:
            first = dict(self.events[0])
            first[key] = value
            with self.assertRaises(ValueError):
                verify.validate(self.manifest, [first] + self.events[1:])
        missing = copy.deepcopy(self.manifest)
        del missing['machine']
        with self.assertRaises(ValueError):
            verify.validate(missing, self.events)
        for raw in ('{"a":1,"a":0}', '{"a":NaN}', '{"a":1e999}'):
            with self.assertRaises(ValueError):
                verify.read_json(raw)

    def test_exit_codes_and_modified_archive(self):
        def run(folder, *extra):
            cmd = [sys.executable, str(Path(verify.__file__)), str(folder), *extra]
            return subprocess.run(cmd, capture_output=True).returncode
        self.assertEqual(run(self.control), 0)
        self.assertEqual(run(self.control, '--expect-manifest', 'wrong'), 2)
        self.assertEqual(run(self.base / 'delay'), 1)
        self.assertEqual(run(self.base / 'missing'), 3)
        with tempfile.TemporaryDirectory() as tmp:
            changed = Path(tmp)
            for f in ('events.jsonl', 'manifest.json', 'index.json'):
                (changed / f).write_bytes((self.control / f).read_bytes())
            with (changed / 'events.jsonl').open('a') as stream:
                stream.write('\n')
            self.assertEqual(run(changed), 2)

    def test_balanced_fresh_processes(self):
        order = verify.orders(20)
        self.assertEqual(sum(p[0] == 'macpoly' for p in order), 10)
        self.assertEqual(order, verify.orders(20))
        with self.assertRaises(ValueError):
            verify.orders(3)
        fresh = verify.TRIALS
        events = copy.deepcopy(self.events)
        events[fresh]['process_start_ns'] = events[0]['process_start_ns']
        with self.assertRaises(ValueError):
            verify.validate(self.manifest, events)


if __name__ == '__main__':
    unittest.main()
