"""Run the original studio driver with a cropped multilayer output before the render starts."""
import json
from pathlib import Path
import sys
from types import SimpleNamespace

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import studio_reference


def render_patch(**kwargs):
    scene = bpy.context.scene
    settings = scene.render
    if (settings.resolution_x, settings.resolution_y, settings.resolution_percentage) != (800, 560, 100):
        raise RuntimeError("Watch film changed")
    extra = sys.argv[sys.argv.index("--")+6:]
    if extra and extra[-1] == "unfiltered":
        extra.pop()
        default = scene.cycles.blur_glossy
        scene.cycles.blur_glossy = 0.0
        Path(settings.filepath).with_suffix(".gloss.json").write_text(
            json.dumps([default, scene.cycles.blur_glossy]))
        if extra == ["full"]:
            return bpy.ops.render.render(**kwargs)
    original_type = settings.image_settings.media_type
    settings.image_settings.media_type = "MULTI_LAYER_IMAGE"
    settings.image_settings.file_format = "OPEN_EXR_MULTILAYER"
    settings.image_settings.color_depth = "32"
    settings.image_settings.exr_codec = "ZIP"
    settings.use_border = settings.use_crop_to_border = True
    # Blender measures from the bottom left and truncates to pixels. Keep
    # both boundaries just inside the intended integer rather than one ULP below.
    x, y, depth = map(int, extra) if extra else (576, 192, 8)
    if not (0 <= depth <= 8 and 0 <= x <= 768 and 0 <= y <= 528):
        raise ValueError("Invalid lighting probe")
    scene.cycles.max_bounces = scene.cycles.diffuse_bounces = depth
    scene.cycles.glossy_bounces = scene.cycles.transmission_bounces = depth
    settings.border_min_x = (x+.01) / 800
    settings.border_max_x = (x+32.01) / 800
    settings.border_min_y = (528.01-y) / 560
    settings.border_max_y = (560.01-y) / 560
    layer = scene.view_layers[0]
    layer.use_pass_glossy_color = layer.use_pass_glossy_direct = layer.use_pass_glossy_indirect = True
    scene.cycles.sample_clamp_indirect = 10
    border = [int(size * getattr(settings, "border_" + endpoint))
              for size, endpoint in [(800, "min_x"), (800, "max_x"), (560, "min_y"), (560, "max_y")]]
    if border != [x, x+32, 528-y, 560-y]:
        raise RuntimeError(f"Bad crop {border}")
    Path(settings.filepath).with_suffix(".crop.json").write_text(json.dumps(border))
    try:
        return bpy.ops.render.render(**kwargs)
    finally:
        settings.image_settings.media_type = original_type


# Only this module's call site is wrapped. Preserve the reference scene,
# startup defaults, color management, report and sample configuration.
class Driver:
    ops = SimpleNamespace(wm=bpy.ops.wm, render=SimpleNamespace(render=render_patch))

    def __getattr__(self, name):
        return getattr(bpy, name)


studio_reference.bpy = Driver()
studio_reference.main()
