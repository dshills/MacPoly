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


def rectangle(w, h):
    return ([(0, h-i) for i in range(h)] + [(i, 0) for i in range(w)]
            + [(w, i) for i in range(h)] + [(w-i, h) for i in range(w)])


def tapered(w, h):
    # Sample a ruled surface along the four sides of a parameter rectangle.
    def point(x, y):
        u, v = x / w, y / h
        return u + 0.2*v + 0.3*u*v, 1.5*v - 0.2*u, 0.2*u*v + 0.15*v

    return tube([point(x, y) for x, y in rectangle(w, h)], 1)


def paint_rails(obj, w, h):
    mesh = obj.data
    for name in ("Unused", "Wall", "Trim"):
        mesh.materials.append(bpy.data.materials.new(name))
    obj.active_material_index = 2
    mesh.uv_layers.new(name="Paint")
    mesh.color_attributes.new(name="Tint", type="FLOAT_COLOR", domain="CORNER")
    points = rectangle(w, h)
    for i, face in enumerate(mesh.polygons):
        face.material_index = 2 if i == 0 else 1
        face.use_smooth = (i == 0) == (w == 1)
        a, b = points[i], points[(i+1) % len(points)]
        for j, (x, y) in zip((face.loop_indices[0], face.loop_indices[-1]), (a, b)):
            uv, color = (4, 5), (0, 0, 1, 0)
            if (w == 1 and a[0] == b[0]) or (h == 1 and a[1] == b[1]):
                cell = min(a[1], b[1]) if w == 1 else min(a[0], b[0])
                uv = (x, y-cell) if w == 1 else (x-cell, y)
                color = (*uv, cell/8, 1)
            mesh.uv_layers[0].data[j].uv = uv
            mesh.color_attributes["Tint"].data[j].color = color


def fill(broken=False, size=None, mixed=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    objects = [tapered(*size)] if size else [duct(40, 1), duct(56, -1)]
    if mixed:
        paint_rails(objects[0], *size)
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
                                    use_interp_simple=mixed and size[0] == 1)
    bpy.ops.object.mode_set(mode="OBJECT")
    result = []
    for obj, n in zip(objects, counts):
        mesh = obj.data
        result.append(dict(
            added=[list(v.co) for v in mesh.vertices if v.index >= 2 * n],
            quads=[list(f.vertices) for f in mesh.polygons if f.index >= n]))
        if mixed:
            caps = [f for f in mesh.polygons if f.index >= n]
            result[-1].update(materials=[f.material_index for f in caps],
                              smooth=[f.use_smooth for f in caps],
                              uv=[list(mesh.uv_layers[0].data[j].uv) for f in caps for j in f.loop_indices],
                              tint=[list(mesh.color_attributes["Tint"].data[j].color)
                                    for f in caps for j in f.loop_indices])
    label = f"{size[0]} × {size[1]}" if size else ("broken" if broken else "complete")
    print(bpy.app.version_string, label, status,
          "added faces", [len(row["quads"]) for row in result])
    if not broken and "FINISHED" not in status:
        raise RuntimeError(f"Grid Fill failed on {label}")
    return result


if "--mixed" in sys.argv:
    reference = [fill(size=size, mixed=True)[0] for size in [(1, 7), (7, 1)]]
elif "--tapered" in sys.argv:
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
