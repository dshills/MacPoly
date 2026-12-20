"""Probe the names, values and partial coverage of Cycles shader output nodes."""
import json
from pathlib import Path
import sys
import tempfile

import bpy
import numpy as np
import OpenEXR


def render(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 8
    scene.cycles.use_denoising = False
    scene.render.resolution_x = scene.render.resolution_y = 32
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = True
    scene.render.image_settings.media_type = "MULTI_LAYER_IMAGE"
    scene.render.image_settings.file_format = "OPEN_EXR_MULTILAYER"
    scene.render.image_settings.color_depth = "32"
    scene.render.filepath = str(path)
    bpy.ops.object.camera_add(location=(0, 0, 2))
    scene.camera = bpy.context.object
    scene.camera.data.type = "ORTHO"
    scene.camera.data.ortho_scale = 3
    bpy.ops.mesh.primitive_plane_add(size=2)
    material = bpy.data.materials.new("Paint")
    bpy.context.object.data.materials.append(material)
    for name, kind, value in [("Tint", "COLOR", (.25, .5, .75, .25)), ("Mask", "VALUE", .375)]:
        aov = bpy.context.view_layer.aovs.add()
        aov.name, aov.type = name, kind
        output = material.node_tree.nodes.new("ShaderNodeOutputAOV")
        output.aov_name = name
        output.inputs["Color" if kind == "COLOR" else "Value"].default_value = value
        assert aov.is_valid
    assert bpy.ops.render.render(write_still=True) == {"FINISHED"}


def measure(path):
    with OpenEXR.File(str(path), separate_channels=True) as image:
        fields = {key: channel.pixels for part in image.parts for key, channel in part.channels.items()
                  if key.startswith(("ViewLayer.Tint.", "ViewLayer.Mask."))}
        alpha = fields["ViewLayer.Tint.A"]
        assert np.isfinite(alpha).all() and alpha.min() == 0 and alpha.max() == 1
        partial = int(np.count_nonzero((alpha > 0) & (alpha < 1)))
        assert partial > 0
        values = {"ViewLayer.Tint." + k: v for k, v in zip("RGBA", (.25, .5, .75, 1))}
        values["ViewLayer.Mask.X"] = .375
        assert fields.keys() == values.keys()
        for key, expected in values.items():
            assert np.allclose(fields[key], alpha * expected, atol=1e-6), key
        return {"partial": partial, "center": {key: float(field[16, 16]) for key, field in fields.items()}}


args = sys.argv[sys.argv.index("--") + 1:]
out = Path(args[0])
with tempfile.TemporaryDirectory(dir=out.parent) as scratch:
    path = Path(scratch).resolve() / "cycles.exr"
    render(path)
    result = measure(path)
    for source in map(Path, args[1:]):
        native = measure(source)
        assert native["center"] == result["center"]
        engine = source.stem.split("-")[0]
        for label, resumed in [("native", 0), ("replay", 4)]:
            receipt = json.loads((out.parent / f"{engine}-{label}.json").read_bytes())
            assert receipt["status"] == "ok" and receipt["result"]["engine"] == engine
            metrics = receipt["result"]["metrics"]
            assert metrics["totalTiles"] == 4 and metrics["resumedTiles"] == resumed
        print(f"{engine}: {native['partial']} partial pixels, all four checkpoints replayed")
    result.update(blender=bpy.app.version_string, build=bpy.app.build_hash.decode("ascii"))
out.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n")
