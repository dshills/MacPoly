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
            mesh.update()
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Shading.blend"),compress=True)

def record(mesh):
    return dict(smooth=sorted(sorted(f.vertices[:]) for f in mesh.polygons if f.use_smooth),
                sharp=sorted(sorted(e.vertices[:]) for e in mesh.edges if e.use_edge_sharp))

evidence = {obj.name:record(obj.data) for obj in bpy.context.scene.objects}
assert len(evidence) == 3
assert [len(evidence[key]["smooth"]) for key in ("Flat","Smooth","Mixed")] == [0,6,3]
assert len(evidence["Mixed"]["sharp"]) == 3
path = folder / "oracle.json"
if author:
    path.write_text(json.dumps(evidence,sort_keys=True,indent=2)+"\n")
else:
    assert evidence == json.loads(path.read_text())
    print("All 18 face and 36 edge shading flags agree")
