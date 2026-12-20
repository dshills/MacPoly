"""Pure-Python checks for Q04 motion verdicts. Also run consumers.py on real exports."""
import json
import math
from pathlib import Path
import struct
import tempfile
import unittest

from consumers import accepted, motion, schedule, summarize
from consumer_path import tower_position


def sample(frame):
    expected = motion(frame, True)
    return [expected["Tower"], expected["Tip"], expected["RotorXYZW"], [1]*9]


class ConsumerTests(unittest.TestCase):
    frames = [0, 0.25, 5/7, 24, 48]

    def setUp(self):
        self.data = {"version": "test", "samples": [sample(f) for f in self.frames]}

    def verdict(self):
        return summarize("Orbit", self.frames, self.data)["status"]

    def test_default_drift_is_never_a_strict_pass(self):
        evidence = {"explicitProfile": "pass", "defaultConsumerGap": True}
        self.assertTrue(accepted(evidence, False))
        self.assertFalse(accepted(evidence, True))
        evidence.update(explicitProfile="fail", defaultConsumerGap=False)
        self.assertFalse(accepted(evidence, False))
        self.assertFalse(accepted(evidence, True))

    def test_schedule_includes_keys_and_held_out_subframes(self):
        doc = {"animations": [{"name": "Turn", "samplers": [{"input": 0}]}],
               "accessors": [{"bufferView": 0, "type": "SCALAR", "componentType": 5126, "count": 3}],
               "bufferViews": [{}]}
        data = json.dumps(doc).encode()
        data += b" " * (-len(data)%4)
        prefix = (struct.pack("<4sIII4s", b"glTF", 2, len(data)+40, len(data), b"JSON")
                  + data + struct.pack("<I4s", 12, b"BIN\0"))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"Windmill.glb"
            path.write_bytes(prefix + struct.pack("<fff", 0, 0.015625, 2))
            frames = schedule(path)
            self.assertTrue({0, 0.375, 1, 47, 48, 0.375/7, 5/7, 1.25, 1.5, 1.75}.issubset(frames))
            frozen = path.with_name("Windmill-pose.glb")
            frozen.write_bytes(path.read_bytes())
            with self.assertRaises(ValueError):
                schedule(frozen)
            for end in [1, math.nan]:
                path.write_bytes(prefix + struct.pack("<fff", 0, 0.015625, end))
                with self.assertRaises(ValueError):
                    schedule(path)

    def test_quaternion_sign_is_immaterial(self):
        self.data["samples"][1][2] = [-x for x in self.data["samples"][1][2]]
        self.assertEqual(self.verdict(), "pass")

    def test_held_out_tip_drift(self):
        self.data["samples"][2][1][0] += 0.00011
        self.assertEqual(self.verdict(), "fail")

    def test_scale_failure(self):
        self.data["samples"][2][3][3] -= 0.00011
        self.assertEqual(self.verdict(), "fail")

    def test_follow_path(self):
        self.assertEqual(tower_position(0), [-1, 2, 0])
        self.assertEqual(tower_position(24), [0, 2, -0.5])
        self.assertEqual(tower_position(48), [1, 2, 0])
        for f, sample in zip(self.frames, self.data["samples"]):
            sample[0] = tower_position(f)
        self.assertEqual(summarize("FollowPath", self.frames, self.data)["status"], "pass")

    def test_lost_orbit(self):
        self.data["samples"][3][0] = [0, 2, 0]
        self.assertEqual(self.verdict(), "fail")

    def test_orientation_failure(self):
        self.data["samples"][1][2] = [0, 0, 0, 1]
        self.assertEqual(self.verdict(), "fail")

    def test_missing_and_invalid_data(self):
        for value in [0, math.nan]:
            self.data["samples"][0][2] = [0, 0, 0, value]
            with self.assertRaises(ValueError):
                self.verdict()
        self.data["samples"].pop()
        with self.assertRaises(ValueError):
            self.verdict()


if __name__ == "__main__":
    unittest.main()
