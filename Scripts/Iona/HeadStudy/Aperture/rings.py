"""Check both possible triangulations in each animated iris projected onto local XY."""
from pathlib import Path
import json
import sys

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ExpressionFrame"))
from lids import parts, data


def cross(a, b):
    return a[..., 0] * b[..., 1] - a[..., 1] * b[..., 0]


def verify(name):
    base = data(name, 'base')
    tracks = json.loads(Path(name, 'tracks.json').read_text())
    for i in range(2):
        ring = parts(base, i)[2][:, :, :2]
        fields = {k: parts(data(name, k + '.key'), i)[2][:, :, :2] for k in tracks}
        worst = 0
        for frame in range(len(tracks['Blink'])):
            eye = ring.copy()
            for k, f in fields.items():
                eye += f * tracks[k][frame]
            v = eye[7] - eye[7].mean(0)
            sv = np.linalg.svd(v, compute_uv=False)
            ratio = sv[0] / sv[1]
            if frame == 0:
                initial = ratio
            worst = max(worst, ratio)
            a, b = eye[:-1], eye[1:]
            v, w = np.roll(a, -1, 1), np.roll(b, -1, 1)
            for first, second in ((v-a, b-a), (b-w, v-w), (v-a, w-a), (b-w, a-w)):
                if not np.all(cross(first, second) > 0):
                    raise ValueError(f"Folded iris in {name} eye {i} at {frame/2}")
        print(name, i, 'ring 7 singular ratio, rest and worst', initial, worst, flush=True)
        if initial > 1.001 or worst > 1.15:
            raise ValueError(f"Pupil stretched in {name} eye {i}")


for name in sys.argv[1:]:
    verify(name)
