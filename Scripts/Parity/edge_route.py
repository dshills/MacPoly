"""Run the Blender edit-mode edge/vertex operators and emit reproducible corner-level signatures."""
import json
from pathlib import Path
import sys

import bmesh
import bpy


def fixed(values):
    return [round(x * 100000) for x in values]


def study(name, w, h, path=None, *, edge=None, ccw=False, faces=None, height=0, seam=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    pts = [[x, y, height if x == 1 else 0] for y in range(h+1) for x in range(w+1)]
    if name == "mixed_offset":
        pts[1][1] = -0.25
    if not faces:
        faces = [[i,i+1,i+w+2,i+w+1] for i in range((w+1)*h) if i%(w+1) != w]
    mesh = bpy.data.meshes.new("Sheet")
    mesh.from_pydata(pts, [], faces)
    obj = bpy.data.objects.new("Patch", mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    for e in mesh.edges:
        if sorted(e.vertices) == (edge or seam):
            e.use_seam = True
            e.use_edge_sharp = True
    slots = [0 if edge else i % 3 for i in range(len(faces))]
    for i in range(3):
        mesh.materials.append(bpy.data.materials.new(str(i)))
    uv = mesh.uv_layers.new()
    for f in mesh.polygons:
        f.material_index = slots[f.index]
        for k in f.loop_indices:
            x, y, z = pts[mesh.loops[k].vertex_index]
            uv.data[k].uv = (x + (10 * f.index if seam else 0), y)
    uvs = [list(v.uv) for v in uv.data]

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE" if edge else "VERT")
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(mesh)
    bm.verts.ensure_lookup_table()
    if edge:
        next(e for e in bm.edges if sorted(v.index for v in e.verts) == edge).select_set(True)
    else:
        for i in path:
            bm.verts[i].select_set(True)
            bm.select_history.add(bm.verts[i])
    bmesh.update_edit_mesh(mesh)
    result = bpy.ops.mesh.edge_rotate(use_ccw=ccw) if edge else bpy.ops.mesh.vert_connect_path()
    assert result == {"FINISHED"}, (name, result)
    bpy.ops.object.mode_set(mode="OBJECT")
    mesh.update()

    def position(v):
        return fixed(mesh.vertices[v].co)

    def edge_signature(e):
        a, b = sorted(position(i) for i in e.vertices)
        return a + b + [int(e.use_seam), int(e.use_edge_sharp), int(e.select)]

    def face_signature(f):
        corners = [position(mesh.loops[k].vertex_index) + fixed(mesh.uv_layers.active.data[k].uv) for k in f.loop_indices]
        offset = corners.index(min(corners))
        return [f.material_index] + sum(corners[offset:] + corners[:offset], [])

    return dict(name=name, points=pts, faces=faces, slots=slots, uvs=uvs, edge=edge, path=path, seam=seam, ccw=ccw,
                count=len(mesh.vertices), edges=sorted(map(edge_signature, mesh.edges)),
                output=sorted(map(face_signature, mesh.polygons)))


rows = []
for ccw in [False, True]:
    direction = "ccw" if ccw else "cw"
    rows.append(study("quads_" + direction, 2, 1, edge=[1,4], ccw=ccw))
    rows.append(study("triangles_" + direction, 1, 1, edge=[0,3], ccw=ccw, faces=[[0,1,3], [0,3,2]]))
    rows.append(study("mixed_" + direction, 2, 1, edge=[1,4], ccw=ccw, faces=[[0,1,4], [1,2,5,4]]))
rows += [
    study("mixed_offset", 2, 1, edge=[1,4], ccw=True, faces=[[0,1,4], [1,2,5,4]]),
    study("diagonal", 1, 1, [0,3]), study("existing", 3, 1, [0,1]),
    study("strip", 3, 1, [0,7]), study("partial", 3, 1, [0,6]),
    study("via_vertex", 2, 2, [0,8]), study("grid", 3, 2, [0,11]),
    study("zigzag", 3, 1, [0,5,2,7]), study("reverse", 3, 2, [11,0]),
    study("uv_seam", 3, 1, [0,7], seam=[1,5]),
    study("fold", 3, 1, [0,7], height=0.25),
]
Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  " + json.dumps(row) for row in rows) + "\n]\n")
