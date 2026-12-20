"""Blender compares all original projector parts with the post-migration GLB."""
import hashlib
import json
from pathlib import Path
import sys

import bpy
from mathutils.kdtree import KDTree


def collect():
    scene = {}
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        assert obj.name not in scene
        bsdf = next(node for node in obj.active_material.node_tree.nodes
                    if node.type == "BSDF_PRINCIPLED")
        color = list(bsdf.inputs["Base Color"].default_value)
        color.extend(bsdf.inputs[key].default_value for key in ["Roughness", "Metallic"])
        scene[obj.name] = ([obj.matrix_world @ v.co for v in obj.data.vertices], color)
    return scene


def distance(first, second):
    index = KDTree(len(first))
    for i, point in enumerate(first):
        index.insert(point, i)
    index.balance()
    return max(index.find(p)[2] for p in second)


root = Path(sys.argv[-1]).resolve()
source = root / "Projector.blend"
inspected = json.loads((root / "inspect.json").read_bytes())
assert hashlib.sha256(source.read_bytes()).hexdigest() == inspected["sourceSHA256"]
bpy.ops.wm.open_mainfile(filepath=str(source), load_ui=False, use_scripts=False)
original = collect()
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(root / "Converted.glb"))
bpy.context.view_layer.update()
restored = collect()
assert len(original) == 104 and original.keys() == restored.keys(), (
    len(original), len(restored), original.keys() ^ restored.keys())
delta, factors = 0.0, 0.0
for part, (vertices, material) in original.items():
    after, actual = restored[part]
    delta = max(delta, distance(vertices, after), distance(after, vertices))
    factors = max(factors, max(abs(x-y) for x, y in zip(material, actual)))
    assert delta < 2e-6 and factors < 1e-6, (part, delta, factors)
report = dict(parts=len(original), originalVertices=sum(len(v) for v, _ in original.values()),
              maxPositionMeters=delta, maxMaterialError=factors)
(root / "comparison.json").write_text(json.dumps(report, indent=2))
print(report)
