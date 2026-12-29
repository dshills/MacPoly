"""Check the delivered textures, shader wiring and UV samples in offline Blender."""
import json
from pathlib import Path
import runpy
import sys

import bpy
import numpy as np


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def triangles(obj):
    """Associate a face with its shape, independent of UV seam splits and slot order."""
    mesh = obj.data
    for face in mesh.polygons:
        check(len(face.vertices) == 3, f"Non-triangle in {obj.name}")
        points = tuple(tuple(mesh.vertices[i].co) for i in face.vertices)
        yield min(points[i:] + points[:i] for i in range(3)), face, obj.material_slots[face.material_index].name


def image_for(socket):
    """Follow a single incoming color path through Normal Map or Separate Color."""
    node = socket.links[0].from_node
    if node.type in {"NORMAL_MAP", "SEPARATE_COLOR"}:
        node = node.inputs["Color"].links[0].from_node
    check(node.type == "TEX_IMAGE", f"Expected a texture for {socket.name}")
    return node.image


def rgb(image):
    # Compare the stored bytes before any sRGB transfer, including the flipped normal Y.
    image.colorspace_settings.name = "Non-Color"
    data = np.empty(len(image.pixels), dtype=np.float32)
    image.pixels.foreach_get(data)
    return np.rint(data.reshape(image.size[1], image.size[0], 4)[:, :, :3] * 255).astype(np.uint8)


out = Path(sys.argv[-1])
package = out / "Roll.macpoly"
bake = json.loads((out / "bake.json").read_text())["bake"]
names = {name for group in bake["sets"] for name in group["objects"]}
patterns = {}
for path in (out / "unbaked/Roll.macpoly/materials").glob("*.json"):
    source = json.loads(path.read_text())
    if source.get("surfacePattern", "none") != "none":
        patterns[source["name"]] = source

bpy.ops.wm.read_factory_settings(use_empty=True)
check(bpy.ops.import_scene.gltf(filepath=str(out / "unbaked/Roll.glb")) == {"FINISHED"}, "Control import failed")
original = {}
for name in names:
    obj = bpy.context.scene.objects[name]
    original[name] = {points: material for points, _, material in triangles(obj)}
    check(len(original[name]) == len(obj.data.polygons), f"Ambiguous source triangles on {name}")

# The original reader resets the scene, imports the baked GLB and records its motion.
runpy.run_path(str(Path(__file__).with_name("challenge_car_blender.py")))
maps = {}
coats = {}
for group in bake["sets"]:
    mat = json.loads((package / "materials" / (group["materialID"] + ".json")).read_text())
    shader, = [n for n in bpy.data.materials[mat["name"]].node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
    coats[mat["name"]] = shader.inputs["Coat Weight"].default_value
    images = {}
    for channel, socket in [("baseColor", "Base Color"), ("metallicRoughness", "Roughness"), ("normal", "Normal")]:
        if channel not in mat["textures"]:
            continue
        image = image_for(shader.inputs[socket])
        if channel == "metallicRoughness":
            check(image == image_for(shader.inputs["Metallic"]), "Split metal and roughness images")
            for field, component in (("Metallic", "Blue"), ("Roughness", "Green")):
                check(shader.inputs[field].links[0].from_socket.name == component, f"Miswired {field}")
        key = mat["textures"][channel]["imageSHA256"]
        png = bpy.data.images.load(str(package / "images" / (key + ".png")))
        expected = rgb(png)
        if channel == "normal":
            expected[:, :, 1] = 255 - expected[:, :, 1]
        actual = rgb(image)
        check(np.array_equal(expected, actual), f"Texture mismatch on {mat['name']} {channel}")
        images[channel] = actual
    maps[mat["name"]] = images

samples = {}
for name in sorted(names):
    obj = bpy.context.scene.objects[name]
    layer = obj.data.uv_layers.active
    check(layer is not None, f"No UVs on {name}")
    for points, face, material in triangles(obj):
        prior = original[name].pop(points)
        if prior not in patterns:
            continue
        images = maps[material]
        check({"baseColor", "normal", "metallicRoughness"} <= images.keys(), f"Missing pattern channel on {name}")
        uv = [layer.data[i].uv for i in face.loop_indices]
        u, v = (sum(c) / 3 for c in zip(*uv))
        check(0 <= u <= 1 and 0 <= v <= 1, f"Out-of-range UV on {name}")
        image = images["baseColor"]
        h, w = image.shape[:2]
        pixel = (min(int(v*h), h-1), min(int(u*w), w-1))
        color = image[pixel]
        # Neither native pattern modulates metal or coat. These select different
        # values on the two materials even when a damaged UV still has color.
        metal = int(images["metallicRoughness"][pixel][2]) / 255
        check(abs(metal - patterns[prior]["metallicFactor"]) <= 0.5/255 + 1e-7, f"Metal changed on {name}")
        check(abs(coats[material] - patterns[prior].get("clearcoatFactor", 0)) < 1e-5, f"Coat changed on {name}")
        samples.setdefault(name + "/" + prior, []).append(color.tobytes())
    check(not original[name], f"Lost triangles on {name}")
counts = {key: dict(faces=len(values), colors=len(set(values))) for key, values in samples.items()}
summary = dict(images=sum(map(len, maps.values())), samples=counts)
(out / "textures.json").write_text(json.dumps(summary, indent=2))
check({key.split("/")[1] for key in counts} == patterns.keys(), "Missing pattern samples")
check({key.split("/")[0] for key in counts} == names, "Missing part samples")
check(all(item["colors"] > 1 for item in counts.values()), "A surface samples only one color")
