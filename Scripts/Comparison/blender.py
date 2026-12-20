"""Run via Blender --background --factory-startup, see BLENDER_COMPARISON.md."""
import csv
import json
import math
from pathlib import Path
import sys
from time import perf_counter_ns

import bpy
import numpy as np


def grid(n):
    # Match pg_mesh_create_plane and its UVs, shifted two units along X.
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=n, y_subdivisions=n, size=2)
    obj = bpy.context.object
    mesh = obj.data
    assert len(mesh.polygons) == n * n and len(mesh.uv_layers) == 1
    for v in mesh.vertices:
        x, y, _ = v.co
        v.co = (x + 2, 0, -y)
    mesh.update()
    bpy.context.view_layer.update()
    return obj


def measure(obj, op, reference=None, *, save=None):
    mod = obj.modifiers.new(name="Benchmark", type=op)
    if op == 'MIRROR':
        mod.use_mirror_merge = False
    elif op == 'ARRAY':
        mod.count = 4
        mod.use_relative_offset = False
        mod.use_constant_offset = True
        mod.constant_offset_displace = (3, 0, 0)
    else:
        mod.levels = 1
        mod.boundary_smooth = 'ALL'
        mod.use_limit_surface = False
    start = perf_counter_ns()
    deps = bpy.context.evaluated_depsgraph_get()
    result = obj.evaluated_get(deps)
    mesh = result.to_mesh()
    nv, nf = len(mesh.vertices), len(mesh.polygons)
    ms = (perf_counter_ns() - start) / 1e6
    bounds = [f(axis) for f in (min, max) for axis in zip(*result.bound_box)]
    if reference or save:
        actual = np.empty(3 * nv, dtype=np.float32)
        mesh.vertices.foreach_get('co', actual)
        if save:
            np.savetxt(save, actual.reshape(-1, 3), fmt="%.10g")
    if reference:
        def ordered(points):
            return points[np.lexsort(points.T)]
        expected = np.loadtxt(reference)
        np.testing.assert_allclose(ordered(actual.reshape(-1, 3)), ordered(expected),
                                   rtol=0, atol=1e-5)
    result.to_mesh_clear()
    obj.modifiers.remove(mod)
    bpy.context.view_layer.update()
    return [ms, nv, nf, *bounds]


def windmill(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.render.fps_base = 1
    assert 'FINISHED' in bpy.ops.import_scene.gltf(filepath=str(path))
    tip = bpy.data.objects['Tip']
    errors = {}
    tower = {}
    for frame in range(0, 49, 6):
        scene.frame_set(frame)
        if frame in (0, 24):
            tx, ty, tz = bpy.data.objects['Tower'].matrix_world.translation
            tower[frame] = [tx, tz, -ty]
        x, y, z = tip.matrix_world.translation
        angle = 2 * math.pi * frame / 48
        ideal = (-2.25 * math.sin(angle), 3 + 2.25 * math.cos(angle), 1.25)
        errors[frame] = math.dist((x, z, -y), ideal) * 1000
    return dict(objects=len(scene.objects), actions=len(bpy.data.actions),
                tip_error_mm=errors, tower_m=tower)


if __name__ == '__main__':
    out = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
    with (out / 'blender.csv').open('w') as stream:
        writer = csv.writer(stream)
        for size in (32, 128):
            obj = grid(size)
            for op in ('MIRROR', 'ARRAY', 'SUBSURF'):
                for i in range(-2, 9):
                    row = measure(obj, op, out / f'{size}{op}.xyz' if i == 8 else None)
                    if i >= 0:
                        writer.writerow([size, op, i, *row])

    report = dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                  types_by_prefix={k: sum(t.startswith(k) for t in dir(bpy.types))
                                   for k in ('GeometryNode', 'ShaderNode', 'CompositorNode')},
                  fresh=windmill(out / 'Windmill.glb'),
                  orbit=windmill(out / 'Orbit.glb'),
                  bundled=windmill(Path('Examples/Windmill.glb').resolve()))
    (out / 'blender.json').write_text(json.dumps(report, indent=2) + '\n')
