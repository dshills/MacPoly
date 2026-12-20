"""Read the published folder from scratch, including external glTF and Wavefront resources."""
import bpy
import json
import sys
from pathlib import Path

root = Path(sys.argv[-1])
cases = {"Complete.glb": [4, 11], "Direct.gltf": [11], "Complete.obj": [4, 11],
         "Direct.usda": [11], "Selected.usdz": [4]}
manifest = json.loads((root / "manifest.json").read_bytes())
if [entry["filename"] for entry in manifest["entries"]] != list(cases):
    raise RuntimeError("Unexpected manifest")
results = {}
for filename, centers in cases.items():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    path = root / filename
    reader = {".obj": bpy.ops.wm.obj_import, ".usda": bpy.ops.wm.usd_import,
              ".usdz": bpy.ops.wm.usd_import}.get(path.suffix, bpy.ops.import_scene.gltf)
    options = {"use_split_groups": True} if path.suffix == ".obj" else {}
    if reader(filepath=str(path), **options) != {"FINISHED"}:
        raise RuntimeError(f"Could not read {filename}")
    bpy.context.view_layer.update()
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    bounds = []
    for obj in meshes:
        xs = [(obj.matrix_world @ v.co).x for v in obj.data.vertices]
        bounds.append([round(min(xs), 5), round(max(xs), 5)])
        if not any(m and m.name.startswith("Amber") for m in obj.data.materials):
            raise RuntimeError(f"Missing material in {filename}")
    materials = sorted(m.name for m in bpy.data.materials)
    if any("ExcludedSlate" in n for n in materials) or sorted(bounds) != [[x-1, x+1] for x in centers]:
        raise RuntimeError(f"Unexpected collection contents in {filename}: {bounds}, {materials}")
    results[filename] = {"xBounds": sorted(bounds), "materials": materials}
output = {"blender": bpy.app.version_string, "build": bpy.app.build_hash.decode(), "files": results}
(root.parent / "blender.json").write_text(json.dumps(output, indent=2) + "\n")
print(output)
