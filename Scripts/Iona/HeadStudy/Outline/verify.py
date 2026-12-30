"""Independent YZ ray test on the reopened portrait grid in millimeters."""
from pathlib import Path
import sys

import numpy as np
from scipy.spatial import cKDTree


def load(path):
    return np.fromfile(path, 'd').reshape(199795, 3) * 1000


def clearance(points, start, sign):
    # Intersect the original grid triangles directly instead of reusing the
    # scattered interpolator which directed the fit. Keep only the near side.
    grid = points[:437*344].reshape(-1, 344, 3)[74:325]
    a, b = grid[1:], grid[:-1]
    c, d = np.roll(a, 1, axis=1), np.roll(b, 1, axis=1)
    faces = np.concatenate([
        np.stack(tri, axis=2).reshape(-1, 3, 3) for tri in [(a, b, c), (b, c, d)]
    ])
    faces = faces[(faces[:, :, 0] * sign > 39).all(axis=1)]
    loop = points[start:start+108]
    indices = cKDTree(faces.mean(1)[:, 1:]).query(loop[:, 1:], k=64)[1]
    near = faces[indices]
    x, y, z = near[:, :, 0], near[:, :, 1], near[:, :, 2]
    u, v, w = y - x, z - x, loop[:, None] - x

    def det(a, b):
        return a[:, :, 1]*b[:, :, 2] - a[:, :, 2]*b[:, :, 1]

    s, t = det(w, v)/det(u, v), det(u, w)/det(u, v)
    offset = x[:, :, 0] + s*u[:, :, 0] + t*v[:, :, 0]
    inside = (s >= 0) & (t >= 0) & (s + t <= 1)
    if not inside.any(axis=1).all():
        raise ValueError("Could not locate the head beneath the attachment.")
    return np.where(inside, offset*sign, -np.inf).max(1) - loop[:, 0]*sign


def sample(points):
    return np.hstack([clearance(points, 159517, 1), clearance(points, 166969, -1)])


def check(name):
    saved = Path(name)
    original = Path('..') / name
    before = load(original / 'base')
    after = load(saved / 'base')
    expected = before + load(original / 'pinna') + load(original / 'throat')
    if np.linalg.norm(expected - after, axis=1).max() > .000201:
        raise ValueError("Unplanned neutral geometry change")
    poses = [sample(after)]
    for key in saved.glob('*.key'):
        delta = load(key)
        if not np.array_equal(delta, load(original / key.name)):
            raise ValueError(f"Expression changed in {key}")
        poses.append(sample(after + delta))
    if len(poses) != 13 or np.min(poses) < 1.2:
        raise ValueError("Unverified attachment in neutral or at an expression endpoint")
    print(name, "initial exposure", np.count_nonzero(sample(before) < 0),
          "minimum clearance after fitting (mm)", np.min(poses))


if __name__ == "__main__":
    for name in sys.argv[1:]:
        check(name)
