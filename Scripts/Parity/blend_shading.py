"""Independent Blender shading oracle. Used in --background mode by blend_shading.sh."""
import bpy
import json
from pathlib import Path
import sys

folder = Path(sys.argv[-1]).resolve()
author = not bpy.data.filepath
if author:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for i,name in enumerate(("Flat","Smooth","Mixed")):
        bpy.ops.mesh.primitive_cube_add(location=(3*i,0,0))
        obj = bpy.context.object
        obj.name = name
        mesh = obj.data
        mesh.name = name
        if i > 0:
            bpy.ops.object.shade_smooth()
        if i == 2:
            for face in mesh.polygons:
                face.use_smooth = face.index % 2 == 0
            for edge in mesh.edges:
                edge.use_edge_sharp = edge.index in (0,3,6)
                edge.use_seam = edge.index in (1,3,7)
            mesh.attributes.new("crease_edge", "FLOAT", "EDGE")
            for j in (0,3,9):
                mesh.attributes["crease_edge"].data[j].value = 1.0
            mesh.uv_layers.new(name="Decal")
            for layer in mesh.uv_layers:
                layer.pin_ensure()
            mesh.attributes[".pn.UVMap"].data[1].value = True
            mesh.attributes[".pn.Decal"].data[4].value = True
            mesh.uv_layers.active_index = 1
            mesh.uv_layers[0].active_render = True
            mesh.update()
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Shading.blend"),compress=True)

def record(mesh):
    creases = mesh.attributes.get("crease_edge")
    pins = {}
    for layer in mesh.uv_layers:
        mask = mesh.attributes.get(".pn." + layer.name)
        if mask:
            pins[layer.name] = [i for i,x in enumerate(mask.data) if x.value]
    return dict(smooth=sorted(sorted(f.vertices[:]) for f in mesh.polygons if f.use_smooth),
                seam=sorted(sorted(e.vertices[:]) for e in mesh.edges if e.use_seam),
                creased=sorted(sorted(e.vertices[:]) for e in mesh.edges if creases and creases.data[e.index].value == 1),
                pins=pins, active=mesh.uv_layers.active.name,
                render=[layer.name for layer in mesh.uv_layers if layer.active_render],
                sharp=sorted(sorted(e.vertices[:]) for e in mesh.edges if e.use_edge_sharp))

evidence = {obj.name:record(obj.data) for obj in bpy.context.scene.objects}
assert len(evidence) == 3
assert [len(evidence[key]["smooth"]) for key in ("Flat","Smooth","Mixed")] == [0,6,3]
assert len(evidence["Mixed"]["sharp"]) == 3
assert len(evidence["Mixed"]["seam"]) == len(evidence["Mixed"]["creased"]) == 3
assert evidence["Mixed"]["pins"] == {"UVMap": [1], "Decal": [4]}
assert evidence["Mixed"]["active"] == "Decal" and evidence["Mixed"]["render"] == ["UVMap"]
path = folder / "oracle.json"
if author:
    path.write_text(json.dumps(evidence,sort_keys=True,indent=2)+"\n")
else:
    assert evidence == json.loads(path.read_text())
    print("All 18 face and 36 edge flags, binary creases, UV pin sets and map selections agree")
