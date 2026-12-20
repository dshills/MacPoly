"""Observe Blender data ownership when two appended objects share a source mesh."""
import bpy
import json
from pathlib import Path
import sys
import tempfile

with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    path = root / "original.blend"
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.mesh.primitive_cube_add()
    first = bpy.context.object
    first.name = "Source A"
    first.data.materials.append(bpy.data.materials.new("Clay"))
    second = first.copy()
    second.name = "Source B"
    bpy.context.collection.objects.link(second)
    bpy.ops.wm.save_as_mainfile(filepath=str(path))
    result = {}
    for reuse in (False, True):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        for name in ("Source A", "Source B", "Source A"):
            status = bpy.ops.wm.append(directory=str(path)+"/Object/", filename=name,
                                       do_reuse_local_id=reuse, link=False)
            assert status == {"FINISHED"}
        objects = list(bpy.context.scene.objects)
        result[str(reuse)] = dict(objects=len(objects), meshes=len({o.data for o in objects}),
                                  materials=len({o.data.materials[0] for o in objects}),
                                  local=all(o.library is None for o in objects))
    result["version"] = bpy.app.version_string
    result["build"] = bpy.app.build_hash.decode()
    print(result)
    Path(sys.argv[sys.argv.index("--")+1]).write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
