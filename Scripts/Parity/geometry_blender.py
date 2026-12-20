"""Blender worker for the un-timed Q08 geometry and attribute oracle."""
import json
from pathlib import Path
import sys

import bpy
from mathutils import Euler, Matrix, Vector


def read(case):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    mesh = bpy.data.meshes.new("Strip")
    mesh.from_pydata(case["vertices"], [], [[0, 1, 4, 3], [1, 2, 5, 4]])
    for slot in range(2):
        mesh.materials.append(bpy.data.materials.new(f"Material {slot}"))
        mesh.polygons[slot].material_index = slot
    uv = mesh.uv_layers.new(name="UVMap")
    for i, value in enumerate(case["uv"]):
        uv.uv[i].vector = value
    crease = mesh.attributes.new("crease_edge", 'FLOAT', 'EDGE')
    for edge in mesh.edges:
        if set(edge.vertices) == {1, 4}:
            edge.use_edge_sharp = bool(case["flags"] & 1)
            edge.use_seam = bool(case["flags"] & 2)
            crease.data[edge.index].value = 1.0 if case["flags"] & 4 else 0.0
    mesh.update()
    obj = bpy.data.objects.new("Cage", mesh)
    scene.collection.objects.link(obj)
    if case["op"] == "array":
        step = bpy.data.objects.new("Step", None)
        scene.collection.objects.link(step)
        step.matrix_world = Matrix.LocRotScale(Vector(case["offset"]), Euler(case["rotation"], 'XYZ'),
                                               Vector(case["scale"]))
        modifier = obj.modifiers.new("Array", "ARRAY")
        modifier.count = case["n"]
        modifier.use_relative_offset = False
        modifier.use_constant_offset = False
        modifier.use_object_offset = True
        modifier.offset_object = step
        modifier.use_merge_vertices = False
    elif case["op"] == "subdivide":
        modifier = obj.modifiers.new("Catmull-Clark", "SUBSURF")
        modifier.levels = case["n"]
        modifier.use_limit_surface = False
        modifier.boundary_smooth = 'ALL'
        modifier.uv_smooth = 'NONE'
    else:
        modifier = obj.modifiers.new("Mirror", "MIRROR")
        modifier.use_mirror_merge = modifier.use_bisect_axis[0] = case["op"] == "bisect"
        modifier.merge_threshold = 1e-6
    obj = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    result = obj.to_mesh()
    try:
        crease = result.attributes.get("crease_edge")
        edges = []
        for edge in result.edges:
            creased = crease is not None and crease.data[edge.index].value > 0.999
            flags = int(edge.use_edge_sharp) + 2*int(edge.use_seam) + 4*int(creased)
            edges.append([*edge.vertices, flags])
        uv = result.uv_layers.active.uv
        faces = [[face.material_index, list(face.normal),
                  [[result.loops[i].vertex_index, *uv[i].vector] for i in face.loop_indices]]
                 for face in result.polygons]
        return {"vertices": [list(v.co) for v in result.vertices], "edges": edges, "faces": faces}
    finally:
        obj.to_mesh_clear()


directory = Path(sys.argv[sys.argv.index("--")+1])
cases = json.loads((directory/"recipes.json").read_text())
report = {"blender": bpy.app.version_string, "build": bpy.app.build_hash.decode(),
          "cases": {name: read(case) for name, case in cases.items()}}
(directory/"blender.json").write_text(json.dumps(report, allow_nan=False))
