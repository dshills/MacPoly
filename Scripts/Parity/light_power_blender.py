"""Author or verify Blender light actions. Compare power including fixed exposure."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

root = Path(sys.argv[-1])
if not bpy.data.filepath:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, 25, 24
    for kind, exposure, mode, peak in [('AREA', 1, 'BEZIER', 480), ('SPOT', -2, 'LINEAR', 960),
                                        ('POINT', 0, 'CONSTANT', 120), ('SUN', 2, 'BEZIER', 2)]:
        data = bpy.data.lights.new(kind, kind)
        lamp = bpy.data.objects.new(kind, data)
        scene.collection.objects.link(lamp)
        data.exposure = exposure
        for frame, factor in [(1, 0), (13, 1), (25, 0.25)]:
            data.energy = factor * peak
            data.keyframe_insert(data_path='energy', frame=frame)
        curve = data.animation_data.action.layers[0].strips[0].channelbags[0].fcurves[0]
        for key in curve.keyframe_points:
            key.interpolation = mode
            if mode == 'BEZIER':
                key.handle_left_type = key.handle_right_type = 'FREE'
                x, y = key.co
                key.handle_left, key.handle_right = (x-2, y), (x+4, y)
        curve.update()
        if kind == 'AREA':
            shared = bpy.data.objects.new('Shared', data)
            scene.collection.objects.link(shared)
            for frame in [1, 25]:
                lamp.location.x = frame / 10
                lamp.keyframe_insert(data_path='location', index=0, frame=frame)
    scene.frame_set(1)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / 'Lights.blend'), compress=False)
    label = 'reference'
else:
    scene = bpy.context.scene
    label = Path(bpy.data.filepath).stem
lights = [o for o in scene.objects if o.type == 'LIGHT']
assert len(lights) == 5
samples = {o.name: [] for o in lights}
for j in range(193):
    scene.frame_set(1+j//8, subframe=(j%8)/8)
    deps = bpy.context.evaluated_depsgraph_get()
    for obj in lights:
        data = obj.evaluated_get(deps).data
        samples[obj.name].append(data.energy * 2**data.exposure)
(root / (label + '.json')).write_text(json.dumps(samples))
