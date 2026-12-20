#!/usr/bin/env python3
"""Exchange MacPoly sparse grids and OpenVDB with Blender's Python distribution."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
import openvdb as vdb


def valid_domain(n, spacing, origin):
    if not 1 <= n <= 96 or not 1e-6 <= spacing <= 1024 or np.linalg.norm(origin) > 1e7:
        raise ValueError("Unsupported cubic domain, pitch or origin")
    if len(origin) != 3 or not np.isfinite(origin).all():
        raise ValueError("Malformed grid origin")


def export_volume(source, destination):
    document = json.loads(source.read_bytes())
    if document["version"] != 1 or not 1 <= len(document["grids"]) <= 16:
        raise ValueError("Unsupported sparse volume")
    n, origin, spacing = document["resolution"], document["origin"], document["spacing"]
    valid_domain(n, spacing, origin)
    transform = vdb.createLinearTransform(voxelSize=spacing)
    transform.postTranslate(tuple(origin))
    grids = []
    for name, values in sorted(document["grids"].items()):
        c = values["components"]
        if c not in (1, 3):
            raise ValueError(f"Invalid component count in {name}")
        flat = np.asarray(values["indices"], np.int64)
        if flat.size and (flat[0] < 0 or flat[-1] >= n**3 or np.any(np.diff(flat) <= 0)):
            raise ValueError(f"Unsorted or out-of-domain indices in {name}")
        a = np.zeros((n, n, n, c), dtype=np.float32)
        a[flat % n, flat // n % n, flat // (n*n)] = np.asarray(values["values"], np.float32).reshape(len(flat), c)
        if not np.isfinite(a).all():
            raise ValueError(f"Invalid samples in {name}")
        grid = vdb.FloatGrid() if c == 1 else vdb.Vec3SGrid()
        grid.name = name
        grid.transform = transform
        grid["macpoly:units"] = values["units"]
        if name == "density":
            grid.gridClass = vdb.GridClass.FOG_VOLUME
        if name == "velocity":
            grid.vectorType = vdb.VectorType.CONTRAVARIANT_RELATIVE
        grid.copyFromArray(a[:, :, :, 0] if c == 1 else a)
        grids.append(grid)
    metadata = {"macpoly:resolution": n, "macpoly:frame": document["frame"], "macpoly:lengthUnit": "m"}
    vdb.write(str(destination), grids=grids, metadata=metadata)


def import_volume(source, destination):
    grids, meta = vdb.readAll(str(source))
    if not 1 <= len(grids) <= 16 or meta.get("macpoly:lengthUnit", "m") != "m":
        raise ValueError("Expected 1–16 grids with world units in metres")
    boxes = [grid.evalActiveVoxelBoundingBox() for grid in grids if grid.activeVoxelCount()]
    if "macpoly:resolution" in meta:
        low, n = np.zeros(3, dtype=np.int64), int(meta["macpoly:resolution"])
    elif boxes:
        low = np.min([box[0] for box in boxes], axis=0)
        n = int(np.max(np.max([box[1] for box in boxes], axis=0) - low)) + 1
    else:
        raise ValueError("Empty volumes require an explicit resolution")
    low_index = tuple(map(int, low))
    origin = grids[0].transform.indexToWorld(low_index)
    spacing = grids[0].transform.voxelSize()[0]
    valid_domain(n, spacing, origin)
    for minimum, maximum in boxes:
        if np.any(np.array(minimum) < low) or np.any(np.array(maximum) >= low+n):
            raise ValueError("Active values extend beyond the declared domain")
    document = dict(version=1, resolution=n, frame=int(meta.get("macpoly:frame", 0)),
                    spacing=spacing, origin=origin, grids={})
    for grid in grids:
        if not isinstance(grid, (vdb.FloatGrid, vdb.Vec3SGrid)) or np.any(np.asarray(grid.background)):
            raise ValueError("Only zero-background float and Vec3S grids are supported")
        if not grid.name or grid.name in document["grids"] or not grid.transform.isLinear:
            raise ValueError("Grids must have unique names and linear transforms")
        for axis in np.vstack([np.zeros(3), np.eye(3)]):
            position = grid.transform.indexToWorld(tuple(low+axis))
            if not np.allclose(position, np.array(origin) + spacing * axis, atol=1e-10, rtol=1e-12):
                raise ValueError("Require aligned, uniform, axis-parallel grids")
        c = 1 if isinstance(grid, vdb.FloatGrid) else 3
        a = np.zeros((n, n, n, c), dtype=np.float32)
        grid.copyToArray(a[:, :, :, 0] if c == 1 else a, ijk=low_index)
        if not np.isfinite(a).all():
            raise ValueError("Non-finite volume sample")
        samples = a.transpose(2, 1, 0, 3).reshape(-1, c)
        active = np.flatnonzero(np.any(samples != 0, axis=1))
        document["grids"][grid.name] = dict(units=grid.metadata.get("macpoly:units", "relative"), components=c,
                                            indices=active.tolist(), values=samples[active].ravel().tolist())
    destination.write_text(json.dumps(document, allow_nan=False, separators=(",", ":")))


def convert(source, destination):
    converters = {(".mpvolume", ".vdb"): export_volume, (".vdb", ".mpvolume"): import_volume}
    fn = converters.get((source.suffix.lower(), destination.suffix.lower()))
    if fn is None:
        raise ValueError("Supply one .mpvolume file and one .vdb file")
    with TemporaryDirectory(dir=destination.parent) as scratch:
        tmp = Path(scratch) / destination.name
        fn(source, tmp)
        tmp.replace(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    convert(args.input, args.output)
