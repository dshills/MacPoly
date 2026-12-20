"""Probe Blender's default Dissolve Vertices. Pass the output JSON path after --."""
import bpy
import json
import math
from pathlib import Path
import sys

def grid(w, h):
    p = [(x, y, 0) for y in range(h+1) for x in range(w+1)]
    f = [[i, i+1, i+w+2, i+w+1] for y in range(h) for i in range(y*(w+1), y*(w+1)+w)]
    return p, f

def fan(sides):
    p = [(math.cos(k*math.tau/sides), math.sin(k*math.tau/sides), 0) for k in range(sides)]
    return p + [(0,0,0)], [[k, (k+1)%sides, sides] for k in range(sides)]

def solve(label, source, selected):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    p, faces = source
    mesh = bpy.data.meshes.new(label)
    mesh.from_pydata(p, [], faces)
    obj = bpy.data.objects.new(label, mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.context.tool_settings.mesh_select_mode = (True, False, False)
    source_id = {tuple(v.co):v.index for v in mesh.vertices}
    for poly in mesh.polygons:
        poly.select = False
    for e in mesh.edges:
        e.select = False
    for v in mesh.vertices:
        v.select = v.index in selected
    bpy.ops.object.mode_set(mode="EDIT")
    assert bpy.ops.mesh.dissolve_verts() == {"FINISHED"}
    bpy.ops.object.mode_set(mode="OBJECT")
    indices = [source_id[tuple(v.co)] for v in mesh.vertices]
    result = [[indices[i] for i in f.vertices] for f in mesh.polygons]
    return dict(label=label, positions=p, faces=faces, selected=selected, vertices=sorted(indices),
                output=result, edges=len(mesh.edges), after=[indices[v.index] for v in mesh.vertices if v.select])

cube = ([(x,y,z) for z in range(2) for y in range(2) for x in range(2)],
        [[0,2,3,1],[4,5,7,6],[0,1,5,4],[1,3,7,5],[3,2,6,7],[2,0,4,6]])
cases = [
    solve("twoSided", ([(0,0,0),(1,0,0),(2,0,0),(2,1,0),(1,1,0),(0,1,0),(1,0.5,0)], [[0,1,6,4,5],[1,2,3,4,6]]), [6]),
    solve("loose", ([(0,0,0),(1,0,0),(1,1,0),(2,0,0)], [[0,1,2]]), [3]),
    solve("quad", grid(1,1), [0]),
    solve("boundary", grid(2,1), [1]),
    solve("fan", fan(6), [6]),
    solve("grid", grid(2,2), [4]),
    solve("adjacent", grid(3,2), [5,6]),
    solve("separate", grid(5,2), [7,10]),
    solve("diagonal", grid(3,3), [5,10]),
    solve("pair", grid(3,1), [1,2]),
    solve("row", grid(3,2), [1,5,9]),
    solve("quadCorner", cube, [0]),
    solve("fanBoundary", fan(6), [0]),
    solve("chain", ([(0,0,0),(1,0,0),(2,0,0),(3,0,0),(3,1,0),(0,1,0)], [[0,1,2,3,4,5]]), [1,2]),
]
Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  "+json.dumps(row) for row in cases) + "\n]\n")
