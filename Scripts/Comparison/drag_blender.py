"""Headless Blender side of drag.py. Read the evaluated object without a mesh copy."""
import json
from pathlib import Path
import resource
import sys
from time import perf_counter_ns

import bpy


def peak_rss():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss  # Darwin bytes


def grid(n):
    # Same vertex order, +Y winding and per-corner UVs as pg_mesh_create_plane.
    verts = [(1 + 2 * x / n, 0, -1 + 2 * z / n) for z in range(n + 1) for x in range(n + 1)]
    faces = []
    for z in range(n):
        for x in range(n):
            i = z * (n + 1) + x
            faces.append((i, i + n + 1, i + n + 2, i + 1))
    mesh = bpy.data.meshes.new("Grid")
    mesh.from_pydata(verts, [], faces)
    uv = mesh.uv_layers.new()
    for loop in mesh.loops:
        x, _, z = verts[loop.vertex_index]
        uv.uv[loop.index].vector = ((x - 1) / 2, (z + 1) / 2)
    mesh.update()
    obj = bpy.data.objects.new("Grid", mesh)
    bpy.context.collection.objects.link(obj)
    mirror = obj.modifiers.new("Mirror", 'MIRROR')
    mirror.use_axis = (True, False, False)
    mirror.use_mirror_merge = False
    sub = obj.modifiers.new("Subdivision", 'SUBSURF')
    sub.levels = 1
    sub.boundary_smooth = 'ALL'
    sub.uv_smooth = 'NONE'
    sub.use_limit_surface = False
    array = obj.modifiers.new("Array", 'ARRAY')
    array.count = 2
    array.use_relative_offset = False
    array.use_constant_offset = True
    array.constant_offset_displace = (8, 0, 0)
    array.use_merge_vertices = False
    return obj


def surface(mesh):
    uv = mesh.uv_layers.active.uv
    return dict(positions=[list(v.co) for v in mesh.vertices],
                faces=[dict(v=list(f.vertices), normal=list(f.normal),
                            uv=[list(uv[i].vector) for i in f.loop_indices]) for f in mesh.polygons])


def run(gesture):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    n, axis = gesture["n"], gesture["axis"]
    obj = grid(n)
    center = obj.data.vertices[len(obj.data.vertices) // 2]
    origin = center.co.copy()
    setup = peak_rss()
    samples = []
    for offset in gesture["offsets"]:
        target = origin.copy()
        target[axis] += offset
        start = perf_counter_ns()
        center.co = target
        obj.data.update()
        edited = perf_counter_ns()
        deps = bpy.context.evaluated_depsgraph_get()
        mesh = obj.evaluated_get(deps).data
        end = perf_counter_ns()
        peak = peak_rss()
        probe = min(mesh.vertices, key=lambda v: (v.co - origin).length_squared).co[axis] - origin[axis]
        samples.append(dict(ms=(end - start) / 1e6, edit_ms=(edited - start) / 1e6, peak_bytes=peak,
                            cage_faces=len(obj.data.polygons), vertices=len(mesh.vertices),
                            faces=len(mesh.polygons), probe=probe))
    return dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                setup_peak_bytes=setup, samples=samples, surface=surface(mesh))


if __name__ == "__main__":
    source, output = map(Path, sys.argv[sys.argv.index("--") + 1:])
    output.write_text(json.dumps(run(json.loads(source.read_text())), allow_nan=False))
