"""Verify all animated half frames of a reopened gallery take in local head space."""
import json
import sys
from pathlib import Path

import numpy as np
from brows import STRANDS
from lids import data, parts, regions
from waterline import surf


def check(name):
    base = data(name, 'base')
    weights = json.loads(Path(name, 'tracks.json').read_text())
    count = len(weights['Blink'])
    if (count not in (145, 155) or len(weights) != 13
            or any(len(v) != count for v in weights.values())):
        raise ValueError(f"Unexpected performance in {name}")
    fields = {key: data(name, key + '.key') for key in weights}
    clearances, shut, roots, ends = [], [], [], []
    for index in range(count):
        q = base.copy()
        for key, field in fields.items():
            if weights[key][index]:
                q += weights[key][index]*field
        # Test ring centers. The first ring lies inside the head. The others
        # must emerge. This is not a triangle intersection test.
        skin = q[:437*344].reshape(437, 344, 3)[32:100, 35:308]
        x, y, z = q[STRANDS].mean(axis=2).transpose(2, 0, 1)
        depth, valid = surf(skin, x, y)
        if not valid.all():
            raise ValueError(f"Brow outside fitted grid in {name}")
        gap = z - depth.reshape(z.shape)
        roots.append(gap[:, 0].max())
        ends.append(gap[:, 1:].min())
        for i in range(2):
            head, white, _, _ = parts(q, i)
            x, y, z = np.vstack([q[span] for span in regions(i)]).T
            clearances.append((z - surf(white, x, y)[0]).min())
            if weights['Blink'][index] >= .999:
                shut.append((z - surf(head, x, y)[0]).max())
    if not shut:
        raise ValueError(f"No full blink in {name}")
    margins = [np.min(clearances), -np.max(shut), -np.max(roots), np.min(ends)]
    print(name, count, "optical, closure, root and emerging strand margins (mm)",
          np.round(margins, 6), flush=True)
    if not np.all(np.array(margins) > [.08, .8, 0, 0]):
        raise ValueError(f"Insufficient lid or brow clearance in {name}")


if __name__ == '__main__':
    for name in sys.argv[1:]:
        check(name)
