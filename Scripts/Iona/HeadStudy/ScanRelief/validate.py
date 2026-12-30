"""Compare two native motion dumps before the action of the body rig."""
import json
from pathlib import Path
import sys

import numpy as np


def read(path):
    return np.fromfile(path, '<f8').reshape(-1, 3)


def surface(vertices):
    # The registered head's first sheet, with a margin around all changed vertices.
    return vertices[:437 * 344].reshape(437, 344, 3)[27:385, 32:310].copy() * 1000


def normals(grid):
    # Check both choices of diagonal for each quad.
    a, b, c, d = grid[:-1, :-1], grid[1:, :-1], grid[1:, 1:], grid[:-1, 1:]
    return np.stack([np.cross(b-a, d-a), np.cross(d-c, b-c),
                     np.cross(c-b, a-b), np.cross(a-d, c-d)])


root, other = map(Path, sys.argv[1:])
before = read(root / 'base')
offsets = read(other / 'base') - before
assert offsets.shape == (199795, 3)
assert not np.any(offsets[:, :2]) and np.abs(offsets).max() < .0015
base, delta = surface(before), surface(offsets)
assert 0 < np.count_nonzero(delta) == np.count_nonzero(offsets)
assert not np.any(delta[[0, -1]]) and not np.any(delta[:, [0, -1]])
tracks = json.loads((root / 'tracks.json').read_text())
assert len(tracks) == 13 and all(len(samples) == 155 for samples in tracks.values())
assert tracks == json.loads((other / 'tracks.json').read_text())
fields = {}
for key in tracks:
    path = key + '.key'
    field = read(root / path)
    assert np.array_equal(field, read(other / path))
    fields[key] = surface(field)

ratios = []
for frame in range(len(tracks['Blink'])):
    p = base + sum(fields[k] * tracks[k][frame] for k in sorted(fields))
    b = normals(p)
    c = normals(p + delta)
    ratio = (b*c).sum(-1) / np.maximum(1e-18, (b*b).sum(-1))
    ratios.append(ratio.min())
print('Moved vertices', np.count_nonzero(delta), 'range (mm)', delta.min(), delta.max())
print('Minimum signed area ratio', np.min(ratios), 'frame', np.argmin(ratios)/2)
assert np.min(ratios) > .45
