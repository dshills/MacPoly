"""Background Blender references for paired duct openings and tapered grids."""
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
    return tube(contour, side)


def tube(contour, side):
    n = len(contour)
    other = [(x, y, z - 2 * side) for x, y, z in contour]
    faces = [(i, n + i, n + (i + 1) % n, (i + 1) % n) for i in range(n)]
    mesh = bpy.data.meshes.new(f"Duct {n}")
    mesh.from_pydata(contour + other, [], faces)
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location.x = 2 * side
    obj.select_set(True)
    return obj


def tapered(w, h):
    # Sample a ruled surface along the four sides of a parameter rectangle.
    def point(x, y):
        u, v = x / w, y / h
        return u + 0.2*v + 0.3*u*v, 1.5*v - 0.2*u, 0.2*u*v + 0.15*v

    contour = ([point(0, h-i) for i in range(h)] + [point(i, 0) for i in range(w)]
               + [point(w, i) for i in range(h)] + [point(w-i, h) for i in range(w)])
    return tube(contour, 1)


def fill(broken=False, size=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    objects = [tapered(*size)] if size else [duct(40, 1), duct(56, -1)]
    counts = [len(obj.data.vertices) // 2 for obj in objects]
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE")
    bpy.ops.mesh.select_all(action="DESELECT")
    for obj, n in zip(objects, counts):
        bm = bmesh.from_edit_mesh(obj.data)
        bm.verts.ensure_lookup_table()
        for edge in bm.edges:
            if all(v.index < n for v in edge.verts):
                if broken and n == 56 and any(v.index == 1 for v in edge.verts):
                    continue
                edge.select_set(True)
        bm.select_history.add(bm.verts[0])
        bmesh.update_edit_mesh(obj.data)
    status = bpy.ops.mesh.fill_grid(span=size[0] if size else 10, offset=0 if size else -3,
                                    use_interp_simple=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    result = []
    for obj, n in zip(objects, counts):
        mesh = obj.data
        result.append(dict(
            added=[list(v.co) for v in mesh.vertices if v.index >= 2 * n],
            quads=[list(f.vertices) for f in mesh.polygons if f.index >= n]))
    label = f"{size[0]} × {size[1]}" if size else ("broken" if broken else "complete")
    print(bpy.app.version_string, label, status,
          "added faces", [len(row["quads"]) for row in result])
    if not broken and "FINISHED" not in status:
        raise RuntimeError(f"Grid Fill failed on {label}")
    return result


if "--tapered" in sys.argv:
    sizes = [(1, 1499), (999, 1), (5, 251)]
    span_limit = bpy.ops.mesh.fill_grid.get_rna_type().properties["span"].hard_max
    print("Blender Grid Fill maximum span", span_limit)
    if max(w for w, _ in sizes) > span_limit:
        raise RuntimeError("This Blender build would clamp the requested span")
    reference = [fill(size=size)[0] for size in sizes]
else:
    reference = fill()
    # Observation only. Native refusal is tested independently of Blender's choice.
    fill(True)
Path(sys.argv[-1]).write_text(json.dumps(reference, allow_nan=False))
