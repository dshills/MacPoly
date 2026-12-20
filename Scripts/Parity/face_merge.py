"""Emit Q11 face merge input and independent corner-level Blender results in a single JSON file."""
import json
import math
from pathlib import Path
import sys

import bpy
import bmesh


def grid(width, height, triangles):
    points = [(x, y, 0) for y in range(height + 1) for x in range(width + 1)]
    faces = []
    for y in range(height):
        for x in range(width):
            a = y * (width + 1) + x
            a, b, c, d = a, a + 1, a + width + 2, a + width + 1
            faces.extend([[a,b,c], [a,c,d]] if triangles else [[a,b,c,d]])
    return points, faces


def probe(name, width=1, height=1, dissolve=False, selected=None, boundary="", **options):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    points, faces = grid(width, height, not dissolve)
    if "fold" in name:
        points[2] = (0, 1, 0.5)
    if "skew" in name:
        points[2] = (0, 0.5, 0)
    if selected is None:
        selected = list(range(len(faces)))
    mesh = bpy.data.meshes.new("Patch")
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new("Patch", mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    for slot in range(2):
        mesh.materials.append(bpy.data.materials.new(f"Slot{slot}"))
    if boundary == "materials":
        mesh.polygons[1].material_index = 1
    for edge in mesh.edges:
        if sorted(edge.vertices) == [0, 3]:
            edge.use_seam = boundary == "seam"
            edge.use_edge_sharp = boundary == "sharp"
    uv = mesh.uv_layers.new()
    for loop in mesh.loops:
        uv.data[loop.index].uv = points[loop.vertex_index][:2]
    if boundary == "uvs":
        uv.data[3].uv = [5,6]
    uv_in = [list(v.uv) for v in uv.data]

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(mesh)
    bm.faces.ensure_lookup_table()
    for i in selected:
        bm.faces[i].select_set(True)
    bmesh.update_edit_mesh(mesh)
    if dissolve:
        result = bpy.ops.mesh.dissolve_faces(use_verts=False)
    else:
        args = dict(uvs=True, vcols=True, seam=True, sharp=True, materials=True, topology_influence=0)
        args.update(options)
        result = bpy.ops.mesh.tris_convert_to_quads(**args)
    assert result == {"FINISHED"}, (name, result)
    bpy.ops.object.mode_set(mode="OBJECT")
    mesh.update()

    def index(vertex):
        return points.index(tuple(mesh.vertices[vertex].co))

    def face_signature(f):
        # Canonicalize starting corner without reversing winding or detaching UVs.
        corners = [[index(mesh.loops[i].vertex_index), *mesh.uv_layers.active.data[i].uv] for i in f.loop_indices]
        offset = corners.index(min(corners))
        return dict(material=f.material_index, selected=f.select, corners=corners[offset:] + corners[:offset])

    return dict(name=name, points=points, faces=faces, uvs=uv_in, selected=selected, boundary=boundary,
                dissolve=dissolve, options=options, count=len(mesh.vertices),
                edges=sorted([*sorted(index(i) for i in e.vertices), int(e.use_seam), int(e.use_edge_sharp)] for e in mesh.edges),
                output=sorted(map(face_signature, mesh.polygons), key=lambda x: x["corners"]))


cases = [
    probe("quad"), probe("grid", 3, 2), probe("partial", 2, 1, selected=[0,1,2], deselect_joined=True),
    probe("fold20", face_threshold=math.radians(20)), probe("fold40", face_threshold=math.radians(40)),
    probe("skew20", shape_threshold=math.radians(20)), probe("skew30", shape_threshold=math.radians(30)),
    probe("region", 2, 2, True), probe("strip", 3, 1, True, selected=[0,1]),
    probe("islands", 5, 1, True, selected=[0,1,3,4]),
]
for boundary in ["materials","seam","sharp","uvs"]:
    cases.append(probe(boundary, boundary=boundary))
    cases.append(probe(boundary + "_off", boundary=boundary, **{boundary: False}))
Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  " + json.dumps(case) for case in cases) + "\n]\n")
