"""Check the cabin's scale, silhouettes and number of parts in two independent readers."""
from pathlib import Path
import json
import sys
import bpy
from pxr import Usd, UsdGeom

root = Path(sys.argv[-1])
expected = json.loads((root / "Cabin.macpoly/scene.json").read_bytes())
count = sum(obj["kind"] == "mesh" for obj in expected["objects"])
report = {}
for extension in ("glb", "usdz"):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    path = root / f"Cabin.{extension}"
    if extension == "glb":
        bpy.ops.import_scene.gltf(filepath=str(path))
    else:
        stage = Usd.Stage.Open(str(path))
        assert sum(bool(obj.IsA(UsdGeom.Mesh)) for obj in stage.Traverse()) == count
        bpy.ops.wm.usd_import(filepath=str(path))
    bpy.context.view_layer.update()
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    assert len(meshes) == count, (len(meshes), count)
    coords = [obj.matrix_world @ v.co for obj in meshes for v in obj.data.vertices]
    extent = [max(v[i] for v in coords)-min(v[i] for v in coords) for i in range(3)]
    assert 1.44 < extent[0] < 1.46 and 0.91 < extent[1] < 0.95 and 1.72 < extent[2] < 1.86, extent
    report[extension] = dict(parts=len(meshes), extent=extent, vertices=len(coords))
assert max(abs(a-b) for a,b in zip(report["glb"]["extent"],report["usdz"]["extent"])) < 0.0001
(root / "cabins.json").write_text(json.dumps(report, indent=2))
print(report)
