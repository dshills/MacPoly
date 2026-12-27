"""Generate mesh selection fixtures in a fresh Blender background process."""
import json
from pathlib import Path
import sys

import bmesh
import bpy


def key(item):
    if isinstance(item, bmesh.types.BMEdge):
        return sorted(v.index for v in item.verts)
    return [item.index]


def sample(obj, axis, mode, seeds, action, **options):
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type=mode)
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(obj.data)
    items = {"VERT": bm.verts, "EDGE": bm.edges, "FACE": bm.faces}[mode]
    by_key = {tuple(key(item)): item for item in items}
    for seed in seeds:
        item = by_key[tuple(seed)]
        item.select_set(True)
        bm.select_history.add(item)
    bmesh.update_edit_mesh(obj.data)
    if action == "mirror":
        status = bpy.ops.mesh.select_mirror(axis={axis}, **options)
    else:
        status = bpy.ops.mesh.select_axis(orientation="LOCAL", axis=axis, **options)
    assert status == {"FINISHED"}, status
    selected = sorted(key(item) for item in items if item.select)
    bpy.ops.object.mode_set(mode="OBJECT")
    return dict(axis="XYZ".index(axis), domain={"VERT": "vertex", "EDGE": "edge", "FACE": "face"}[mode],
                seeds=seeds, action=action, selected=selected, **options)


def sheet(axis):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    points = []
    for y in range(3):
        for x in range(5):
            co = [0, 0, 0]
            co[axis] = x - 2
            co[(axis + 1) % 3] = y - 1
            points.append(co)
    faces = [(i, i+1, i+6, i+5) for i in range(10) if i % 5 < 4]
    mesh = bpy.data.meshes.new("Sheet")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Offset", mesh)
    bpy.context.collection.objects.link(obj)
    obj.location = (10, 11, 12)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    return obj


def samples():
    for index, axis in enumerate("XYZ"):
        obj = sheet(index)
        for mode, seeds in [("VERT", [[0], [7]]), ("EDGE", [[0, 1], [2, 7]]),
                            ("FACE", [[0], [5]])]:
            for extend in (False, True):
                yield sample(obj, axis, mode, seeds, "mirror", extend=extend)
        for sign in ("POS", "NEG", "ALIGN"):
            for threshold in (0.000001, 0.0001, 1.0, 1.1):
                yield sample(obj, axis, "VERT", [[0], [8]], "side", sign=sign, threshold=threshold)


Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  " + json.dumps(row) for row in samples()) + "\n]\n")
