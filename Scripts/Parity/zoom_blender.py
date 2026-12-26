"""Author and evaluate Blender cameras, including a shared data-block and an animated parent."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

root = Path(sys.argv[-1])
if bpy.data.filepath == "":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, 25, 24
    scene.render.resolution_x, scene.render.resolution_y = 720, 1280
    scene.render.resolution_percentage = 100
    rail = bpy.data.objects.new("Truck", None)
    scene.collection.objects.link(rail)
    for frame, pos in [(1, 0), (12, 2), (25, 0)]:
        rail.location.y = pos
        rail.keyframe_insert(data_path="location", index=1, frame=frame)
    for name, fit, mode in (("Wide", "HORIZONTAL", "BEZIER"), ("Tall", "VERTICAL", "LINEAR"),
                            ("Auto", "AUTO", "CONSTANT")):
        lens = bpy.data.cameras.new(name)
        camera = bpy.data.objects.new(name, lens)
        scene.collection.objects.link(camera)
        camera.parent = rail
        lens.sensor_fit = fit
        lens.sensor_width, lens.sensor_height = 32, 24
        for frame, value in [(1, 24), (13, 68), (25, 38)]:
            lens.lens = value
            lens.keyframe_insert(data_path="lens", frame=frame)
        curve = lens.animation_data.action.layers[0].strips[0].channelbags[0].fcurves[0]
        for key in curve.keyframe_points:
            key.interpolation = mode
            if mode == "BEZIER":
                key.handle_left_type = key.handle_right_type = 'FREE'
                x, y = key.co
                key.handle_left, key.handle_right = (x-2, y), (x+4, y)
        curve.update()
        if name == "Wide":
            scene.camera = camera
            other = bpy.data.objects.new("Shared", lens)
            scene.collection.objects.link(other)
            other.location.x = 1
            for frame, pos in [(1, 0), (25, 3)]:
                camera.location.z = pos
                camera.keyframe_insert(data_path="location", index=2, frame=frame)
    scene.frame_set(1)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Cameras.blend"), compress=False)
    label = "reference"
else:
    scene = bpy.context.scene
    label = Path(bpy.data.filepath).stem
cams = [o for o in scene.objects if o.type == 'CAMERA']
assert len(cams) == 4 and scene.camera.name == "Wide"
samples = {o.name: [] for o in cams}
for j in range(193):
    scene.frame_set(1+j//8, subframe=(j%8)/8)
    deps = bpy.context.evaluated_depsgraph_get()
    for obj in cams:
        evaluated = obj.evaluated_get(deps)
        p = evaluated.calc_matrix_camera(deps, x=scene.render.resolution_x, y=scene.render.resolution_y)
        samples[obj.name].append(18 * p[0][0])
(root / (label + ".json")).write_text(json.dumps(samples))
