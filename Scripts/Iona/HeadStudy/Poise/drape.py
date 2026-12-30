"""Local millimetre study on the evaluated Silver bust and its matching crew neck."""

from pathlib import Path
import sys

import numpy as np


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def alter(points):
    x, y, z = points.T
    depth = smooth(-45, 40, z)
    low = smooth(-65 - 32 * depth, -158 + 18 * depth, y)
    # Match occiput() for the groom. Fade at the temples and below the hairline.
    skull = (19 * smooth(-16, -70, z) * smooth(78, 29, abs(x))
             * np.exp(-((y + 47) / 73)**2) * smooth(-124, -80, y))
    nape = (12 * smooth(-26, -72, z) * np.exp(-((y + 114) / 26)**2)
            * smooth(-56, -82, y))
    # Apply the same smooth shear to the skin and collar, including their back seams.
    back = (-4 + 24 * smooth(-118, -6, z)) * low + skull + nape
    dy = low * (1.9 - .20 * (z + 30) + 3.8 * smooth(40, 86, abs(x)))
    return np.column_stack((-x * low * .067, dy, -back))


def normals(q):
    a, b = q[:-1], q[1:]
    c, d = np.roll(b, 1, axis=1), np.roll(a, 1, axis=1)
    return np.stack([np.cross(b-a, d-a), np.cross(d-c, b-c),
                     np.cross(c-b, a-b), np.cross(a-d, c-d)])


def check(title, points, shift):
    before = normals(points.reshape(-1, 344, 3))
    after = normals((points + shift).reshape(-1, 344, 3))
    ratio = (before * after).sum(-1) / (before * before).sum(-1)
    print(title, "minimum signed area ratio", ratio.min())
    if not np.all(np.isfinite(ratio) & (ratio > .45)):
        raise ValueError("Excessive compression in " + title)


def load(name):
    return np.fromfile(name, "<f8").reshape(-1, 3) * 1000


out = Path(sys.argv[1])
out.mkdir()
head, raw, shirt = map(load, ("base", "raw", "cloth"))
skin = head[:437*344]
d = np.zeros_like(head)
d[:len(skin)] = alter(skin)
if np.any(d[(head[:, 2] >= 0) & (head[:, 1] >= -80)]):
    raise ValueError("Facial vertices changed")
shift = alter(shirt)
for name, shape in [("neutral", head), ("rest", raw)]:
    check(name, shape[:len(skin)], d[:len(skin)])
check("collar", shirt, shift)
(d * .001).astype("<f8").tofile(out / "head.bin")
(shift * .001).astype("<f8").tofile(out / "cotton.bin")
