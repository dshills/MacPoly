"""Independent W01 process. Do not read MacPoly output before measuring."""
import csv
import json
from pathlib import Path
import sys

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Comparison'))
from blender import grid, measure

out = Path(sys.argv[sys.argv.index('--') + 1])
with (out / 'samples.csv').open('x') as stream:
    writer = csv.writer(stream)
    for n in (32, 128):
        obj = grid(n)
        for op in ('MIRROR', 'ARRAY', 'SUBSURF'):
            for trial in range(-2, 9):
                path = out / f'{n}{op}.xyz' if trial == 8 else None
                row = measure(obj, op, save=path)
                if trial >= 0:
                    writer.writerow([n, op, trial, *row])
(out / 'reference.json').write_text(json.dumps(dict(
    version=bpy.app.version_string, build=bpy.app.build_hash.decode()
)))
