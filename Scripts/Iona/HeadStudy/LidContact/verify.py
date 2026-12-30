"""Sample the fitted optical sheets at the reopened take's native half-frame weights."""
import json
from pathlib import Path
import sys
import numpy as np
from fit import data, parts, regions, surf


def verify(name):
    base = data(name, 'base')
    tracks = json.loads((Path(name) / 'tracks.json').read_text())
    correction = tracks.pop('Lid contact')
    assert len(tracks) == 12 and len(correction) == 145
    fields = {key: data(name, key + '.key') for key in tracks}
    fields['Blink'] += data(name, 'shift')
    effect = data(name, 'effect')
    moves = np.loadtxt(Path(name) / 'moves')*1000
    for j, label in enumerate(('Gaze', 'Look leftward')):
        for i in range(2):
            for span in regions(i):
                fields[label][span, 2] += moves[j, i]
    clearances, shut = [], []
    for index, amount in enumerate(correction):
        q = base + amount*effect
        for key, field in fields.items():
            weight = tracks[key][index]
            if weight:
                q += weight*field
        for i in range(2):
            head, white, _, _ = parts(q, i)
            for span in regions(i):
                x, y, z = q[span].T
                clearances.append((z - surf(white, x, y)[0]).min())
                if tracks['Blink'][index] >= .999:
                    shut.append((z - surf(head, x, y)[0]).max())
    assert np.min(clearances) > .08 and np.max(shut) < -.8, name
    print(name, "minimum optical clearance and closure margin (mm)", min(clearances), -max(shut))


if __name__ == '__main__':
    for name in sys.argv[1:]:
        verify(name)
