"""Independent Blender operator and corner-domain readback, run in background."""
import json
from pathlib import Path
import sys

import bpy
import bmesh


def sample(case):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = bpy.data.meshes.new("Strip")
    obj = bpy.data.objects.new("Strip", m)
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    m.from_pydata(case["vertices"], [], case["faces"])
    for key in ("uv", "detail"):
        layer = m.uv_layers.new(name=key)
        for k, loop in enumerate(layer.data):
            loop.uv = case[key][k]
    paint = m.color_attributes.new("Paint", "FLOAT_COLOR", "CORNER")
    for k, loop in enumerate(paint.data):
        loop.color = case["color"][k]
    for k, face in enumerate(m.polygons):
        face.material_index = k
        face.use_smooth = bool(k % 2)
    for edge in m.edges:
        edge.use_seam = edge.use_edge_sharp = True
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(m)
    bm.faces.ensure_lookup_table()
    for i in case["selection"]:
        bm.faces[i].select_set(True)
    bmesh.update_edit_mesh(m)
    assert "MESH_OT_extrude_faces_indiv" in bpy.ops.mesh.extrude_faces_move.get_rna_type().properties
    status = bpy.ops.mesh.extrude_faces_move(
        MESH_OT_extrude_faces_indiv={"mirror": False},
        TRANSFORM_OT_shrink_fatten={"value": case["distance"], "use_even_offset": False})
    assert status == {"FINISHED"}, status
    bpy.ops.object.mode_set(mode="OBJECT")
    faces = []
    for f in m.polygons:
        loops = [dict(v=m.loops[i].vertex_index,
                      uv=list(m.uv_layers["uv"].data[i].uv),
                      detail=list(m.uv_layers["detail"].data[i].uv),
                      color=list(m.color_attributes["Paint"].data[i].color)) for i in f.loop_indices]
        faces.append(dict(selected=f.select, smooth=f.use_smooth, material=f.material_index, loops=loops))
    return dict(vertices=[list(v.co) for v in m.vertices],
                edges=[[*e.vertices, int(e.use_edge_sharp)+2*int(e.use_seam)] for e in m.edges],
                faces=faces)


source, output = map(Path, sys.argv[sys.argv.index("--")+1:])
result = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(),
              samples=[sample(case) for case in json.loads(source.read_text())])
output.write_text(json.dumps(result))
