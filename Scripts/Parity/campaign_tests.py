"""Adversarial Q02 checks. No renderer, network or third-party modules needed."""
import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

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

    def test_build_pin_is_not_inferred_from_candidate_evidence(self):
        for version, (build, signature) in verify.REFERENCES.items():
            reference = dict(version='Blender ' + version, build=build, sha256=signature)
            verify.check_reference(reference, version)
            if version != verify.PINNED:
                with self.assertRaises(ValueError):
                    verify.check_reference(reference)
            for field in reference:
                with self.assertRaises(ValueError):
                    verify.check_reference(dict(reference, **{field: '0'*64}), version)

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

    def test_capture_replays_with_explicit_reference(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(campaign, 'verify', wraps=verify.verify) as replay:
                campaign.write_events(Path(tmp), self.manifest, '5.3.1')
                replay.assert_called_once_with(Path(tmp), '5.3.1')

    def test_grid_replay_corroborates_raw_output_independently(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            root = out / 'block-000/blender'
            root.mkdir(parents=True)
            reference = root / 'reference.json'
            reference.write_text(json.dumps(dict(version='5.3.0', build=verify.REFERENCES['5.3.0'][0])))
            row = '32,MIRROR,8,0.125,2178,2048,-3,0,-1,3,0,1\n'
            csvfile = root / 'samples.csv'
            csvfile.write_text(row)
            xyz = root / '32MIRROR.xyz'
            xyz.write_text('1 2 3\n' * 2178)
            sample = dict(block=0, product='blender', case='32MIRROR', trial=8, duration_ms=0.125,
                          shape=verify.result_shape('32MIRROR'), output=campaign.coordinates(xyz, 2178))

            def replay(events):
                raw = {xyz.relative_to(out).as_posix(): verify.file_hash(xyz)}
                return list(verify.corroborate_grid(out, dict(orders=[['blender']]), raw, events, '5.3.0'))

            self.assertEqual(replay([sample]), [sample])
            for events in ([], [sample, sample], [dict(sample, duration_ms=.01)], [dict(sample, trial=7)]):
                with self.assertRaises(ValueError):
                    replay(events)
            xyz.write_text('1 2 4\n' * 2178)
            with self.assertRaisesRegex(ValueError, 'coordinates'):
                replay([sample])
            reference.write_text('{}')
            with self.assertRaisesRegex(ValueError, 'consumer'):
                replay([sample])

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
