"""Run in background Blender. Compare two duct openings in one Edit mode operation."""
import json
from math import cos, sin, tau
from pathlib import Path
import sys

import bmesh
import bpy


def duct(n, side):
    contour = []
    for i in range(n):
        a = i * tau / n
        x = 1.3 * cos(a) + 0.08 * cos(2 * a)
        y = side * (0.87 * sin(a) + 0.04 * sin(3 * a))
        z = 0.16 * sin(2 * a) + 0.045 * cos(3 * a)
        contour.append((x, y, z))
    other = [(x, y, z - 2 * side) for x, y, z in contour]
    faces = [(i, n + i, n + (i + 1) % n, (i + 1) % n) for i in range(n)]
    mesh = bpy.data.meshes.new(f"Duct {n}")
    mesh.from_pydata(contour + other, [], faces)
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location.x = 2 * side
    obj.select_set(True)
    return obj


def fill(broken):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    objects = [duct(40, 1), duct(56, -1)]
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE")
    bpy.ops.mesh.select_all(action="DESELECT")
    for obj, n in zip(objects, (40, 56)):
        bm = bmesh.from_edit_mesh(obj.data)
        bm.verts.ensure_lookup_table()
        for edge in bm.edges:
            if all(v.index < n for v in edge.verts):
                if broken and n == 56 and any(v.index == 1 for v in edge.verts):
                    continue
                edge.select_set(True)
        bm.select_history.add(bm.verts[0])
        bmesh.update_edit_mesh(obj.data)
    status = bpy.ops.mesh.fill_grid(span=10, offset=-3, use_interp_simple=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    result = []
    for obj, n in zip(objects, (40, 56)):
        mesh = obj.data
        result.append(dict(
            added=[list(v.co) for v in mesh.vertices if v.index >= 2 * n],
            quads=[list(f.vertices) for f in mesh.polygons if f.index >= n]))
    print(bpy.app.version_string, "broken" if broken else "complete", status,
          "added faces", [len(row["quads"]) for row in result])
    return result


reference = fill(False)
Path(sys.argv[-1]).write_text(json.dumps(reference, allow_nan=False))
# Observation only. Native refusal is tested independently of Blender's choice.
fill(True)
