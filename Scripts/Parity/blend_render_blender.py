"""One render check per process, so a crash names the step that caused it."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

mode, source, target = sys.argv[sys.argv.index("--") + 1:]
if source != "factory":
    bpy.ops.wm.open_mainfile(filepath=source, load_ui=False, use_scripts=False)
scene = bpy.context.scene
missing = [i.name for i in bpy.data.images if i.source in {"FILE", "TILED"} and 0 in i.size]
assert not missing, f"Images did not load: {missing}"
if mode == "author":
    bpy.ops.wm.save_as_mainfile(filepath=target)
elif mode == "settings":
    # Values that do not crash but give wrong output when they are zero.
    render = scene.render
    assert render.image_settings.color_depth == "8" and render.image_settings.view_settings.view_transform == "Standard"
    assert [render.bake.normal_r, render.bake.normal_g, render.bake.normal_b] == ["POS_X", "POS_Y", "POS_Z"]
    assert render.ffmpeg.audio_mixrate == 48000 and render.ffmpeg.audio_channels == "STEREO"
    assert scene.view_settings.view_transform == "AgX" and scene.display_settings.display_device == "sRGB"
    assert scene.eevee.gi_irradiance_pool_size == "16" and scene.unit_settings.mass_unit == "KILOGRAMS"
    assert bpy.context.view_layer.freestyle_settings.mode == "EDITOR" and scene.safe_areas.title[0] > 0
    assert all(o.track_axis == "POS_Y" and o.up_axis == "Z" for o in bpy.data.objects if o.type == "MESH")
elif mode == "resave":
    bpy.ops.wm.save_as_mainfile(filepath=target, compress=True)
elif mode == "bake":
    obj = next(o for o in bpy.data.objects if o.type == "MESH")
    if not obj.data.uv_layers:
        obj.data.uv_layers.new(name="UVMap")
    image = bpy.data.images.new("Bake", 32, 32, float_buffer=True)
    for slot in obj.material_slots:
        nodes = slot.material.node_tree.nodes
        node = nodes.new("ShaderNodeTexImage")
        node.image = image
        nodes.active = node
    for other in bpy.data.objects:
        other.select_set(other == obj)
    bpy.context.view_layer.objects.active = obj
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 4
    bpy.ops.object.bake(type="DIFFUSE", pass_filter={"COLOR"})
    assert max(image.pixels[:]) > 0.05, "The bake is black."
else:
    scene.render.engine = mode
    scene.render.resolution_x = scene.render.resolution_y = 48
    scene.render.resolution_percentage = 100
    # Motion blur evaluates the shutter curve. EEVEE filters with every sample.
    scene.render.use_motion_blur = True
    scene.camera = scene.camera or next(o for o in bpy.data.objects if o.type == "CAMERA")
    if mode == "CYCLES":
        scene.cycles.device = "CPU"
        scene.cycles.samples = 4
    scene.render.image_settings.file_format = "PNG"
    scene.render.film_transparent = True
    scene.render.filepath = target
    bpy.ops.render.render(write_still=True)
    pixels = bpy.data.images.load(target).pixels[:]
    lit = sum(1 for i in range(0, len(pixels), 4) if pixels[i + 3] > 0.5 and max(pixels[i:i + 3]) > 0.02)
    empty = sum(1 for i in range(3, len(pixels), 4) if pixels[i] < 0.5)
    print(f"LIT {lit} EMPTY {empty}")
    assert lit > 40 and empty > 40, f"Expected a lit object on an empty background, not {lit} lit, {empty} empty."
print("CHECK OK", flush=True)
