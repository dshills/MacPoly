"""Verify a reopened fit at every frame and intermediate half frame."""
import json
from pathlib import Path
import sys

import numpy as np

from auricle import HEAD, EAR, STARTS
from verify import load, sample


def affected(delta, nasal):
    chunks = []
    grids = [(0, HEAD)]
    if not nasal:
        grids.extend((s, EAR) for s in STARTS)
    for start, (rows, cols, _) in grids:
        grid = np.arange(rows*cols).reshape(rows, cols) + start
        a, b = grid[:-1], grid[1:]
        quad = np.stack([a, b, np.roll(b, 1, 1), np.roll(a, 1, 1)], axis=-1)
        quad = quad[np.any(delta[quad] != 0, axis=(-2, -1))]
        if not len(quad):
            raise ValueError("Expected edits in each grid")
        chunks.append(quad[:, [[0, 1, 2], [2, 3, 0], [1, 2, 3], [3, 0, 1]]].reshape(-1, 3))
    return np.concatenate(chunks)


def check(name, nasal=False):
    saved = Path(name)
    original = Path('..') / name
    old, new = [load(d / 'base') for d in (original, saved)]
    if nasal:
        expected = old + load(original / 'ridge')
    else:
        expected = old + load(original / 'pinna') + load(original / 'throat')
    if np.linalg.norm(expected-new, axis=1).max() > .000201:
        raise ValueError("Unexpected neutral geometry change")
    tracks = json.loads((saved / 'tracks.json').read_text())
    if tracks != json.loads((original / 'tracks.json').read_text()):
        raise ValueError("Performance changed")
    fields = []
    for tag in tracks:
        file = tag + '.key'
        field = load(saved / file)
        if not np.array_equal(field, load(original / file)):
            raise ValueError(f"Performance offsets changed for {tag}")
        fields.append(field)
    weights = np.array(list(tracks.values())).T
    if weights.shape != (145, 13):
        raise ValueError("Expected 73 frames with 13 moving shapes")
    # Buried ear roots must still sit inside the temple, including at isolated
    # endpoints. Intersect the actual grid, independently of the fitted surface.
    gap = min(sample(new + field).min() for field in fields)
    triangles = affected(new-old, nasal)
    verts = np.unique(triangles)
    indices = np.searchsorted(verts, triangles)
    a, b = old[verts], new[verts]
    # Only active offsets need evaluating. Reuse results for identical local poses.
    active = [(w, f) for w, f in zip(weights.T, fields) if f.any()]
    poses = set()
    ratio = 1.0

    def normals(x):
        corners = x[indices]
        return np.cross(corners[:, 1]-corners[:, 0], corners[:, 2]-corners[:, 0])

    for frame in range(len(weights)):
        pose = tuple(w[frame] for w, _ in active)
        if pose in poses:
            continue
        poses.add(pose)
        motion = np.zeros_like(old)
        for w, field in active:
            if w[frame]:
                motion += w[frame] * field
        gap = min(gap, sample(new + motion).min())
        before, after = normals(a + motion[verts]), normals(b + motion[verts])
        area = (before*after).sum(axis=1)/(before*before).sum(axis=1)
        if not (area > .35).all():
            raise ValueError(f"Compressed or inverted patch in {name} at frame {frame/2}")
        ratio = min(ratio, area.min())
    if not np.isfinite(gap) or gap < 1.2:
        raise ValueError(f"Attachment too shallow for {name}")
    print(name, "frames", len(weights), "unique", len(poses), "triangles", len(triangles),
          "min projected area", ratio, "min buried depth (mm)", gap, flush=True)


if __name__ == '__main__':
    nasal = sys.argv[1:2] == ["--nasal"]
    for name in sys.argv[2 if nasal else 1:]:
        check(name, nasal)
