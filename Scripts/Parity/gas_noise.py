"""Read actual modular Mantaflow fields and verify separate bake/free behavior."""
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

import bpy
import numpy as np
import openvdb as vdb


def hashes(folder):
    return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in folder.glob("*.vdb")}


def sample(path, name, n):
    grid = vdb.read(str(path), name)
    values = np.zeros((n, n, n), dtype=np.float32)
    grid.copyToArray(values)
    assert np.isfinite(values).all() and values.max() > 0 and values.min() >= 0
    assert np.count_nonzero(values) == grid.activeVoxelCount()
    pitch = tuple(grid.transform.voxelSize())
    assert pitch == (2 / n,) * 3
    return values, {"active": int(grid.activeVoxelCount()), "peak": float(values.max()), "pitch": pitch[0]}


def probe(root):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_end = 4
    bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=8, radius=.28, location=(0, 0, -.5))
    flow = bpy.context.object.modifiers.new("Source", "FLUID")
    flow.fluid_type = "FLOW"
    bpy.context.view_layer.update()
    flow.flow_settings.flow_type = "SMOKE"
    flow.flow_settings.flow_behavior = "INFLOW"
    flow.flow_settings.temperature = 2
    bpy.ops.mesh.primitive_cube_add(size=2)
    domain = bpy.context.object.modifiers.new("Domain", "FLUID")
    domain.fluid_type = "DOMAIN"
    bpy.context.view_layer.update()
    d = domain.domain_settings
    d.resolution_max = 16
    d.domain_type = "GAS"
    d.cache_directory = str(root)
    d.cache_type = "MODULAR"
    d.cache_resumable = True
    d.cache_frame_start = 1
    d.cache_frame_end = 4
    d.use_noise = True
    d.noise_strength = 1
    d.noise_scale = 2
    states = []

    def action(operator, expected):
        assert operator() == {"FINISHED"}
        flags = [d.has_cache_baked_data, d.has_cache_baked_noise]
        assert flags == expected
        states.append({"op": operator.idname(), "data": flags[0], "noise": flags[1]})

    action(bpy.ops.fluid.bake_data, [True, False])
    data = hashes(root / "data")
    assert len(data) == 4 and not hashes(root / "noise")
    action(bpy.ops.fluid.bake_noise, [True, True])
    assert data == hashes(root / "data") and len(hashes(root / "noise")) == 4
    fields = []
    for frame in range(1, 5):
        _, base = sample(root / "data" / f"fluid_data_{frame:04}.vdb", "density", 16)
        high, detail = sample(root / "noise" / f"fluid_noise_{frame:04}.vdb", "density_noise", 32)
        blocks = high.reshape(16, 2, 16, 2, 16, 2)
        detail["maxBlockRange"] = float(np.ptp(blocks, axis=(1, 3, 5)).max())
        assert detail["maxBlockRange"] > 0
        fields.append({"frame": frame, "base": base, "detail": detail})
    action(bpy.ops.fluid.free_noise, [True, False])
    assert not hashes(root / "noise") and data == hashes(root / "data")
    return {"blender": bpy.app.version_string, "build": bpy.app.build_hash.decode("ascii"),
            "baseUnchanged": True, "states": states, "fields": fields}


out = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
with tempfile.TemporaryDirectory(dir=out.parent) as scratch:
    # Mantaflow writes a local 24 MiB wavelet tile in the working directory.
    parent = Path.cwd()
    try:
        os.chdir(scratch)
        report = probe(Path(scratch).resolve())
    finally:
        os.chdir(parent)
out.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
