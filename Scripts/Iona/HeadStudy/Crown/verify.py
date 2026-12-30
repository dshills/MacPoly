"""Compare each saved project with its source and its paired portrait."""
import hashlib
import json
from pathlib import Path
import sys

import numpy as np


def payloads(path):
    return {
        f.relative_to(path): hashlib.sha256(f.read_bytes()).digest()
        for f in path.rglob("*") if f.is_file()
    }


def check(source, output, wave):
    first, second = payloads(source), payloads(output)
    assert first.keys() == second.keys()
    changed = {f for f in first if first[f] != second[f]}
    mesh, = (p for p in changed if p.suffix == ".mpmesh")
    allowed = {Path("manifest.json"), mesh}
    if wave:
        allowed.add(Path("scene.json"))
    assert changed == allowed, (source, changed)
    old = json.loads((source / "scene.json").read_bytes())
    new = json.loads((output / "scene.json").read_bytes())
    guides = new.pop("grooms")
    assert (old.pop("grooms") != guides) == wave and old == new
    # The two source meshes can differ at the fitted neckline. Compare the
    # actual patch, including its positions in the corner array. MPMS v2
    # stores two floats and a flag byte per corner on this inactive map.
    raw, updated = (np.fromfile(folder / mesh, dtype=np.uint8) for folder in (source, output))
    assert raw.shape == updated.shape
    marker = b"Rest portrait"
    pos = raw.tobytes().index(marker) + len(marker)
    changed_bytes = np.flatnonzero(raw != updated)
    index, byte = np.divmod(changed_bytes - pos, 9)
    assert byte.max() < 4 and index.min() >= 0 and index.max() < (436 * 344 - 120) * 4
    assert np.unique(index).size == 436 * 8
    return (changed_bytes - pos).tobytes(), updated[changed_bytes].tobytes(), guides


if __name__ == "__main__":
    portraits, walks, out = map(Path, sys.argv[1:])
    for name in ("Kenji", "Amara", "Evan", "Priya"):
        project = name + ".macpoly"
        # Expected results only. The styling pass has no names or per-actor inputs.
        portrait = check(portraits / project, out / "Projects" / project, name == "Evan")
        walk = check(walks / project, out / "Walk" / project, name == "Evan")
        assert portrait == walk, f"UV patch or groom differs between takes for {name}"
        print(name, "matched UV patch and grooms, unchanged motion, materials and images")
