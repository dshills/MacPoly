"""Prepare the original, local Vision eye contours for both solvers."""
import json
from pathlib import Path
import shutil
import sys

import numpy as np

source = Path(sys.argv[1])
names = set(sys.argv[2:])
for line in Path("marks").read_text().splitlines():
    path, record = line.split(" ", 1)
    name = Path(path).stem.removesuffix("-Front")
    names.remove(name)
    data = json.loads(record)
    for key in ("lp", "rp", "left", "right", "brow"):
        points = np.asarray(data[key])
        if (points.ndim != 2 or points.shape[1] != 2 or not np.isfinite(points).all()
                or len(points) < (1 if key in ("lp", "rp") else 4)):
            raise ValueError("Missing or invalid eye contour in " + path)
    Path(name, "reference.json").write_text(record)
    shutil.copyfile(source / path, Path(name, "Front.png"))
if names:
    raise ValueError("No face detected for " + ", ".join(sorted(names)))
