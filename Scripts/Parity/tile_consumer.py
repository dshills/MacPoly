"""Import the Q15 GLB into Blender and compare the paint and normal atlas to all native tiles."""
import json
from pathlib import Path
import sys

import bpy

root = Path(sys.argv[-1]).resolve()
package = root / "Daybreak.macpoly"
scene = json.loads((package / "scene.json").read_text())
images = {item["id"]: package / "images" / (item["sha256"] + ".png")
          for item in scene["resources"]["imageResources"]}
native = next(m for p in (package / "materials").glob("*.json")
              if (m := json.loads(p.read_text()))["name"] == "Woven print")
bpy.ops.wm.read_factory_settings(use_empty=True)
if "FINISHED" not in bpy.ops.import_scene.gltf(filepath=str(root / "Daybreak.glb")):
    raise RuntimeError("Blender rejected the atlas GLB")
obj = next(obj for obj in bpy.context.scene.objects
           if obj.type == "MESH" and "speaker cloth" in obj.name)
if len(obj.data.uv_layers) != 2:
    raise ValueError("Expected two UV maps")
layer = obj.data.uv_layers[1]
uv = [tuple(loop.uv) for loop in layer.data]
material = obj.data.materials[0]
nodes = material.node_tree.nodes
textures = [node for node in nodes if node.type == "TEX_IMAGE"]
if len(textures) != 2:
    raise ValueError("Expected base color and tangent normal maps")
samples = 0
max_error = 0
for node in textures:
    atlas = node.image
    role = "baseColor" if atlas.colorspace_settings.name == "sRGB" else "normal"
    source = native["textures"][role]
    if not node.inputs["Vector"].links or node.inputs["Vector"].links[0].from_node.uv_map != layer.name:
        raise ValueError(f"Wrong UV map for {role}")
    cols = atlas.size[0] // 2
    if abs(min(p[0] for p in uv) - 2 / cols) > 1e-6 or abs(max(p[1] for p in uv) - (1 - 2 / cols)) > 1e-6:
        raise ValueError("Wrong atlas border")
    atlas.colorspace_settings.name = "Non-Color"
    for tile, key in {"1001": source["imageID"], **source["udimTiles"]}.items():
        image = bpy.data.images.load(str(images[key]), check_existing=False)
        image.colorspace_settings.name = "Non-Color"
        if tuple(image.size) != (cols, cols):
            raise ValueError(f"Wrong size of tile {tile}")
        x = (int(tile) - 1001) % 10
        y = 1 - (int(tile) - 1001) // 10
        for a in (0, cols // 4, cols // 2, cols * 3 // 4, cols - 1):
            for b in (0, cols // 4, cols // 2, cols * 3 // 4, cols - 1):
                i = 4 * (b * cols + a)
                j = 4 * ((b + y * cols) * (2 * cols) + x * cols + a)
                expected = image.pixels[i:i+4]
                observed = atlas.pixels[j:j+4]
                max_error = max(max_error, *(abs(u - v) for u, v in zip(expected, observed)))
                samples += 1
        bpy.data.images.remove(image)
if samples != 200 or max_error > 0.5 / 255:
    raise ValueError(f"{samples} samples, maximum difference {max_error}")
print(json.dumps({"blender": bpy.app.version_string, "atlasPixels": samples,
                  "maximumError": max_error, "tileSize": cols}))
