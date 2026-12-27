"""Generate exact edge selections for every ordered pair on small Blender meshes."""
import itertools
import json
import math
from pathlib import Path
import sys

import bmesh
import bpy


def study(points, faces):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mesh = bpy.data.meshes.new("Fill")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Fill", mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE")
    bm = bmesh.from_edit_mesh(mesh)
    by_pair = {tuple(sorted(v.index for v in e.verts)): e for e in bm.edges}
    keys = sorted(by_pair)
    assert len(keys) <= 53  # masks fit exact JSON integers
    edges = [by_pair[k] for k in keys]
    masks = []
    for first, active in itertools.permutations(edges, 2):
        bpy.ops.mesh.select_all(action="DESELECT")
        bm.select_history.clear()
        for edge in (first, active):
            edge.select_set(True)
            bm.select_history.add(edge)
        bmesh.update_edit_mesh(mesh)
        assert bpy.ops.mesh.shortest_path_select(use_fill=True) == {"FINISHED"}
        masks.append(sum(1 << i for i, edge in enumerate(edges) if edge.select))
    bpy.ops.object.mode_set(mode="OBJECT")
    return dict(points=points, faces=faces, edges=keys, masks=masks)


def studies():
    for w, h in [(2, 2), (3, 2), (3, 3), (4, 3), (5, 4)]:
        points = [(x, y, 0) for y in range(h) for x in range(w)]
        quads = [(i, i+1, i+w+1, i+w) for i in range(w*(h-1)) if i%w < w-1]
        yield study(points, quads)
        yield study(points, [t for a, b, c, d in quads for t in [(a, b, c), (a, c, d)]])
    for n in range(3, 9):
        ring = [(math.cos(2*math.pi*i/n), math.sin(2*math.pi*i/n), 0) for i in range(n)]
        yield study(ring, [list(range(n))])
        sides = [(i, (i+1)%n, (i+1)%n+n, i+n) for i in range(n)]
        yield study(ring + [(x, y, 1) for x, y, _ in ring], sides)


Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  " + json.dumps(row) for row in studies()) + "\n]\n")
