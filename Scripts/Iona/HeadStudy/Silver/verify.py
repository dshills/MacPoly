"""Compare two sampled Studio performances, with both triangle splits in the nose patch."""
import json
from pathlib import Path
import sys
import numpy as np

def patch(root,name):
    xyz = np.fromfile(root/name, '<f8').reshape(199795,3)
    return xyz[:437*344].reshape(437,344,3)[157:248,125:220].copy()*1000

def normals(g):
    a,b,c,d = g[:-1,:-1], g[1:,:-1], g[1:,1:], g[:-1,1:]
    return np.stack([np.cross(b-a, d-a), np.cross(d-c, b-c),
                     np.cross(c-b, a-b), np.cross(a-d, c-d)])

source, edited = map(Path, sys.argv[1:])
a, b = [patch(root, "base") for root in (source, edited)]
tracks, replay = [json.loads((root/"tracks.json").read_text()) for root in (source, edited)]
assert len(tracks)==13 and tracks==replay
fields = {}
for key, values in tracks.items():
    name = key + ".key"
    assert len(values)==145 and (source/name).read_bytes()==(edited/name).read_bytes()
    fields[key] = patch(source, name)
ratios = []
for frame in range(145):
    delta = sum(fields[k]*tracks[k][frame] for k in sorted(fields))
    before,after = normals(a+delta), normals(b+delta)
    ratios.append(np.min((before*after).sum(-1)/(before*before).sum(-1)))
print("13 animated fields identical at 145 half frames. Minimum nose triangle projected area ratio", np.min(ratios), "at", np.argmin(ratios)/2)
if not np.all(np.array(ratios)>.45):
    raise ValueError("Excessive compression at nose")
