"""Q16. Compare GLB and OpenUSD map connections against the native reference samples."""
import json
import math
from pathlib import Path
import struct
import sys

import bpy
from pxr import Usd

root = Path(sys.argv[-1]).resolve()
expected = json.loads((root / "expected.json").read_text())
stage = Usd.Stage.Open(str(root / "Surface.usda"))
glb = (root / "Surface.glb").read_bytes()
json_length, = struct.unpack_from("<I", glb, 12)
data = json.loads(glb[20:20 + json_length])
binary = memoryview(glb)[28 + json_length:]
materials = {material["name"]: material for material in data["materials"]}
if set(materials) != set(expected) or len(expected) != 7:
    raise ValueError("Seven projected materials must be exported.")


def read_map(prim, name, slot, *, color):
    path = Path(prim.GetChild(name).GetAttribute("inputs:file").Get().resolvedPath)
    texture = data["textures"][slot["index"]]
    image = data["images"][texture["source"]]
    view = data["bufferViews"][image["bufferView"]]
    start = view.get("byteOffset", 0)
    if path.read_bytes() != binary[start:start + view["byteLength"]]:
        raise ValueError(f"USD and GLB contain different texture data for {name}.")
    source = bpy.data.images.load(str(path), check_existing=False)
    try:
        source.alpha_mode = "CHANNEL_PACKED"
        source.colorspace_settings.name = "Non-Color"
        if tuple(source.size) != (32, 32):
            raise ValueError(f"Unexpected texture size for {name}.")
        row = list(source.pixels[:128])
        if color:
            for i, value in enumerate(row):
                if i % 4 != 3:
                    row[i] = value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
        return row
    finally:
        bpy.data.images.remove(source)


def check_link(shader, socket, source, channel):
    connections = shader.GetAttribute("inputs:" + socket).GetConnections()
    if len(connections) != 1 or not str(connections[0]).endswith(f"/{source}.outputs:{channel}"):
        raise ValueError(f"Broken connection at {shader.GetPath()}.{socket}")


maximum = [0.0] * 6
for name, reference in expected.items():
    mode = {"continuous": "BLEND", "cutout": "MASK"}.get(name, "OPAQUE")
    material = materials[name]
    if material.get("alphaMode", "OPAQUE") != mode:
        raise ValueError(f"Unexpected alpha mode for {name}.")
    pbr = material["pbrMetallicRoughness"]
    prim = stage.GetPrimAtPath("/Scene/Materials/" + name)
    shader = prim.GetChild("PreviewSurface")
    check_link(shader, "diffuseColor", "DiffuseTexture", "rgb")
    check_link(shader, "roughness", "PackedTexture", "g")
    check_link(shader, "metallic", "PackedTexture", "b")
    if mode != "OPAQUE":
        check_link(shader, "opacity", "DiffuseTexture", "a")
        threshold = shader.GetAttribute("inputs:opacityThreshold").Get()
        if (mode == "MASK" and threshold != 0.5) or (mode == "BLEND" and threshold not in (0, None)):
            raise ValueError(f"Wrong USD opacity threshold for {name}.")
    color = read_map(prim, "DiffuseTexture", pbr["baseColorTexture"], color=True)
    packed = read_map(prim, "PackedTexture", pbr["metallicRoughnessTexture"], color=False)
    for i, row in enumerate(reference):
        sample = color[i * 4:i * 4 + 4] + packed[i * 4 + 1:i * 4 + 3]
        for index, (actual, target) in enumerate(zip(sample, row, strict=True)):
            error = abs(actual - target)
            if not math.isfinite(error) or error > (0.0045 if index < 3 else 0.002):
                raise ValueError(f"{name} x={i} channel={index}: {actual} versus {target}")
            maximum[index] = max(maximum[index], error)
print(json.dumps({"blender": bpy.app.version_string, "patches": len(expected),
                  "samples": len(expected) * 32, "errorRGBA_Roughness_Metallic": maximum}))
