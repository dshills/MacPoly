"""Q32 independent author and optical measurement. No rendering."""
import json
from math import radians
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

mode, folder = sys.argv[sys.argv.index("--")+1:]
root = Path(folder)


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "Portrait"
    scene.render.resolution_x = 720
    scene.render.resolution_y = 1280
    scene.render.resolution_percentage = 100

    def add(data, name, parent=None):
        item = bpy.data.objects.new(name, data)
        scene.collection.objects.link(item)
        item.parent = parent
        n = len(scene.objects)
        item.location = (n * .25, .5, 2 - n)
        item.rotation_euler = (.15 * n, -.3, .4)
        return item

    anchor = add(None, "Rail")
    for key, fit in [("Long", "VERTICAL"), ("Wide", "HORIZONTAL"), ("Portrait", "AUTO")]:
        data = bpy.data.cameras.new(key)
        data.sensor_fit = fit
        data.sensor_width = 32
        data.sensor_height = 24
        data.lens = 42
        data.clip_start, data.clip_end = .125, 350
        camera = add(data, key, anchor)
        if key == "Long":
            scene.camera = camera
        if key == "Portrait":
            data.type, data.ortho_scale = "ORTHO", 7.5

    for name, kind in [("Sky", "SUN"), ("Desk", "POINT"), ("Key", "SPOT"), ("Softbox", "AREA")]:
        data = bpy.data.lights.new(name, type=kind)
        data.color = (.8, .25, .1)
        data.energy = 2.5
        data.use_shadow = name != "Desk"
        if name == "Sky":
            data.exposure = 1
        if name == "Desk":
            data.use_custom_distance = True
            data.cutoff_distance = 12
        if name == "Key":
            data.spot_size, data.spot_blend = radians(80), .25
        if name == "Softbox":
            data.shape, data.size, data.size_y = "RECTANGLE", 2, 3
        add(data, name, anchor)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Source.blend"), compress=False)
    # Blender's own scene-only control has no interface blocks.
    bpy.data.libraries.write(str(root / "Library.blend"), {scene}, fake_user=True, compress=False)
    scene.camera.data.type = "PANO"
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Panorama.blend"), compress=False, copy=True)
    scene.camera.data.type = "PERSP"
    scene.objects["Softbox"].data.shape = 'DISK'
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Disk.blend"), compress=False, copy=True)


def measure(name):
    bpy.ops.wm.open_mainfile(filepath=str(root / (name + ".blend")), load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    deps = bpy.context.evaluated_depsgraph_get()
    values = {}
    for obj in scene.objects:
        if obj.type not in ("CAMERA", "LIGHT"):
            continue
        data = obj.data
        row = dict(kind=data.type, matrix=[v for r in obj.matrix_world for v in r])
        if obj.type == "CAMERA":
            projection = obj.calc_matrix_camera(deps, x=scene.render.resolution_x, y=scene.render.resolution_y)
            row["projection"] = [v for r in projection for v in r]
            row["clip"] = [data.clip_start, data.clip_end]
        else:
            row["rgb"] = list(data.color)
            row["power"] = data.energy * 2**data.exposure
            row["castsShadows"] = data.use_shadow
            row["range"] = data.cutoff_distance if data.use_custom_distance else None
            if data.type == 'AREA':
                row["area"] = [data.size, data.size_y]
                assert data.shape == "RECTANGLE"
            if data.type == 'SPOT':
                row["cone"] = [data.spot_size, data.spot_blend]
        values[obj.name] = row
    return dict(active=scene.camera.name, objects=values,
                size=[scene.render.resolution_x, scene.render.resolution_y])


if mode == "author":
    build()
elif mode == "library":
    control = measure("Library")
    assert control["active"] == "Long" and len(control["objects"]) == 7
elif mode == "compare":
    result = dict(build=bpy.app.build_hash.decode(), blender=bpy.app.version_string,
                  original=measure("Source"), native=measure("Returned"))
    (root / "measurements.json").write_text(json.dumps(result, sort_keys=True, indent=2))
else:
    raise ValueError(mode)
