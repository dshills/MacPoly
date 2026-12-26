"""Blender worker for materialized W01 with downstream readback."""
import csv
import os
import sys
from time import perf_counter_ns as now

import bpy
import numpy as np


def grid(n, curved):
    vertices, faces, uvs = [], [], []
    for j in range(n + 1):
        for i in range(n + 1):
            x, z = 2*i/n - 1, 2*j/n - 1
            vertices.append((2 + x, x*x/4 + z*z/8 if curved else 0, z))
            if i == n or j == n:
                continue
            b = j*(n + 1) + i
            faces.append((b, b+n+1, b+n+2, b+1))
            shift = 0.125 if curved and i >= n//2 else 0
            for v in faces[-1]:
                uvs.extend((v % (n+1)/n + shift, (v // (n+1))/n))
    mesh = bpy.data.meshes.new("Grid")
    mesh.from_pydata(vertices, [], faces)
    mesh.uv_layers.new(name="UVMap").uv.foreach_set("vector", np.asarray(uvs, dtype=np.float32))
    mesh.update()
    return mesh


def create(mesh, op):
    obj = bpy.data.objects.new("Grid", mesh)
    if op == "MIRROR":
        obj.modifiers.new("Mirror", "MIRROR").use_mirror_merge = False
    if op in ("ARRAY", "STACK"):
        array = obj.modifiers.new("Array", "ARRAY")
        array.count = 4 if op == "ARRAY" else 2
        array.use_relative_offset = False
        array.use_constant_offset = True
        array.constant_offset_displace = (3, 0, 0)
        array.use_merge_vertices = False
    if op in ("SUBSURF", "STACK"):
        sub = obj.modifiers.new("Catmull-Clark", "SUBSURF")
        sub.levels = 1
        sub.use_limit_surface = False
        sub.uv_smooth = "NONE"
        sub.boundary_smooth = "ALL"
    return obj


def read(mesh):
    xyz = np.empty(3*len(mesh.vertices), dtype=np.float32)
    uv = np.empty(2*len(mesh.loops), dtype=np.float32)
    mesh.vertices.foreach_get("co", xyz)
    mesh.uv_layers.active.uv.foreach_get("vector", uv)
    p = xyz.reshape(-1, 3).astype(np.float64)
    t = uv.reshape(-1, 2).astype(np.float64)
    return (*p.sum(axis=0), np.square(p).sum(), *t.sum(axis=0), np.square(t).sum())


def run(writer, n, op, profile):
    collection = bpy.context.scene.collection
    if profile != "disabled":
        base = grid(n, op == "STACK")
        obj = create(base, op)
        collection.objects.link(obj)
    if profile == "pose":
        obj.shape_key_add(name="Basis")
        shape = obj.shape_key_add(name="Lift")
        shape.data[len(base.vertices)//2].co.y += 1/8 if op == "STACK" and os.getenv("W01_FOLD") == "1" else 1/64
    for trial in range(-2, 9):
        if profile == "disabled":
            # New object, mesh and modifier stack ensure no evaluated result can be reused.
            candidate = grid(n, op == "STACK")
            obj = create(candidate, op)
        start = now()
        if profile == "disabled":
            collection.objects.link(obj)
        elif profile == "pose":
            shape.value = (trial + 3)/16
        elif profile == "dirty":
            if op == "STACK":
                obj.modifiers[0].constant_offset_displace.x = 3 + (trial + 3)/64
            else:
                base.vertices[len(base.vertices)//2].co.y = (trial + 3)/2048
                base.update()
        result = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
        result.calc_loop_triangles()
        triangles = len(result.loop_triangles)
        ready = now()
        moments = read(result)
        done = now()
        writer.writerow([n, op, profile, trial, ready-start, done-ready, len(result.vertices),
                         len(result.polygons), len(result.loops), triangles, *moments, -1, -1, -1, -1])
        if profile == "disabled":
            bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.meshes.remove(candidate)
    if profile != "disabled":
        bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.meshes.remove(base)


if (bpy.app.version_string, bpy.app.build_hash.decode()) != ("5.3.0", "02f0899d78e3"):
    raise ValueError("This profile requires the pinned Blender 5.3.0 build 02f0899d78e3")
bpy.ops.wm.read_factory_settings(use_empty=True)
output, *sizes = sys.argv[sys.argv.index("--") + 1:]
with open(output, "w", newline="") as stream:
    writer = csv.writer(stream)
    for size in sizes:
        for op in ("MIRROR", "ARRAY", "SUBSURF", "STACK"):
            for profile in (("pose",) if os.getenv("W01_POSE") == "1" else ("disabled", "dirty", "resident")):
                run(writer, int(size), op, profile)
