"""Run Blender --background --factory-startup --disable-autoexec --python-exit-code 1 --python SCRIPT -- FILE."""
import bmesh
import bpy
import json
from pathlib import Path
import sys

bpy.ops.wm.read_factory_settings(use_empty=True)
# A twisted strip with an expensive middle route. Stable IDs are compared as
# point offsets, unordered edge endpoint pairs, or polygon offsets.
points = [(x, y, 4 if x == 2 and y == 1 else 0) for y in range(4) for x in range(5)]
faces = [(i, i+1, i+6, i+5) for i in range(15) if i%5 < 4]
mesh = bpy.data.meshes.new("Sheet")
mesh.from_pydata(points, [], faces)
obj = bpy.data.objects.new("Study",mesh)
bpy.context.collection.objects.link(obj)
obj.select_set(True)
bpy.context.view_layer.objects.active = obj

def pair(edge):
    return sorted(v.index for v in edge.verts)

def path(mode, start, end, **options):
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type=mode)
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(mesh)
    items = dict(VERT=bm.verts, EDGE=bm.edges, FACE=bm.faces)[mode]
    items.ensure_lookup_table()
    for index in [start, end]:
        elem = (next(edge for edge in items if pair(edge) == index) if mode == "EDGE" else items[index])
        elem.select_set(True)
        bm.select_history.add(elem)
    bmesh.update_edit_mesh(mesh)
    assert bpy.ops.mesh.shortest_path_select(**options) == {"FINISHED"}
    result = sorted((pair(item) if mode == "EDGE" else item.index) for item in items if item.select)
    bpy.ops.object.mode_set(mode="OBJECT")
    return result

# The edit command toggles an already selected pair. The underlying route
# query still returns the path, so compare these separately at the command level.
if "--endpoint-pairs" in sys.argv:
    pairs = []
    for mode, row in [("VERT", list(range(5))), ("FACE", list(range(4))),
                      ("EDGE", [[i, i+1] for i in range(4)])]:
        for last in (1, len(row)-1):
            for selected, skipped in [(1, 0), (1, 1), (1, 2), (2, 1), (2, 2), (3, 2)]:
                for offset in range(-2, 4):
                    result = path(mode, row[last], row[0], use_topology_distance=True,
                                  nth=selected, skip=skipped, offset=offset)
                    pairs.append(dict(domain={"VERT": "vertex", "FACE": "face", "EDGE": "edge"}[mode],
                                      selected=selected, skipped=skipped, offset=offset, last=last,
                                      indices=sorted(row.index(item) for item in result)))
    Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  " + json.dumps(row) for row in pairs) + "\n]\n")
    sys.exit(0)

tests = []
for mode, start, end in [
    ("VERT",5,9), ("VERT",0,18), ("VERT",15,19), ("VERT",10,18),
    ("EDGE",[5,6],[8,9]), ("EDGE",[0,5],[4,9]), ("EDGE",[0,1],[15,16]), ("EDGE",[15,16],[18,19]),
    ("FACE",0,3), ("FACE",0,11), ("FACE",8,11), ("FACE",0,10)
]:
    case = dict(domain={"EDGE":"edge","FACE":"face","VERT":"vertex"}[mode],
                start=start if mode == "EDGE" else [start], end=end if mode == "EDGE" else [end])
    for name, options in [
        ("metric",{}), ("steps",dict(use_topology_distance=True)), ("step",dict(use_face_step=True)),
        ("fill",dict(use_fill=True)), ("alternate",dict(skip=1)), ("offset",dict(skip=2,offset=1))
    ]:
        result = path(mode,start,end,**options)
        case[name] = result if mode == "EDGE" else [[i] for i in result]
    tests.append(case)
Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  "+json.dumps(x) for x in tests) + "\n]\n")
