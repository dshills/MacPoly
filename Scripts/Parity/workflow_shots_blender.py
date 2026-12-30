"""Blender background control for edit, save and reopen. Run offline with --factory-startup."""
import json
from pathlib import Path
import sys
import time

import bpy
from mathutils import Matrix, Quaternion, Vector

ROOT = Path(__file__).resolve().parents[2]


def check(value, detail):
    if not value:
        raise RuntimeError(detail)


def run(folder, name):
    source = ROOT / "Examples" / (name + ".macpoly")
    objects = json.loads((source / "scene.json").read_bytes())["objects"]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(folder / (name + ".glb")))
    watch = name == "CinematicWatchMacro"
    scene = bpy.context.scene
    scene.render.resolution_x, scene.render.resolution_y = 768, 432
    check(len(bpy.data.meshes) == (42 if watch else 33), "Unexpected mesh count")
    if watch:
        camera = scene.objects["MacroBokehCam"]
        scene.camera = camera
        camera.data.sensor_fit = "HORIZONTAL"
        camera.data.sensor_width = 36
        camera.data.lens = 56
    else:
        # glTF omits the area light. Restore its shape and transform explicitly.
        entry = next(o for o in objects if o["name"] == "WindowSunSoftbox")
        props, tr = entry["light"], entry["transform"]
        lamp = bpy.data.lights.new("WindowSunSoftbox", type="AREA")
        lamp.shape = "RECTANGLE"
        lamp.size, lamp.size_y = props["areaWidth"], props["areaHeight"]
        lamp.energy, lamp.color = props["intensity"], props["color"]
        ob = bpy.data.objects.new("WindowSunSoftbox", lamp)
        scene.collection.objects.link(ob)
        x, y, z, w = tr["rotation"]
        ob.matrix_world = Matrix.Rotation(1.5707963267948966, 4, "X") @ Matrix.LocRotScale(
            Vector(tr["translation"]), Quaternion((w, x, y, z)), Vector(tr["scale"]))
        scene.objects["WindowSun"].data.energy = 11
    bpy.context.view_layer.update()
    prefix = folder / name
    original = prefix.with_suffix(".blend")
    check(not original.exists(), "Need fresh Blender output")
    bpy.ops.wm.save_as_mainfile(filepath=str(original), compress=False)

    def values():
        scene = bpy.context.scene
        if watch:
            return [scene.camera.data.lens]
        return [scene.objects[n].data.energy for n in ("WindowSun", "WindowSunSoftbox")]

    trials = []
    for i in range(3):
        target = folder / f"{name}-{i}.blend"
        check(not target.exists(), "Existing control file")
        t = time.perf_counter()
        bpy.ops.wm.open_mainfile(filepath=str(original), use_scripts=False)
        opened = time.perf_counter()
        check(values() == ([56] if watch else [11, 5.5]), "Wrong source")
        start = time.perf_counter()
        if watch:
            bpy.context.scene.camera.data.lens = 70
        else:
            for light in ("WindowSun", "WindowSunSoftbox"):
                bpy.context.scene.objects[light].data.energy /= 8
        bpy.context.view_layer.update()
        revised = time.perf_counter()
        bpy.ops.wm.save_as_mainfile(filepath=str(target), compress=False)
        saved = time.perf_counter()
        bpy.ops.wm.open_mainfile(filepath=str(target), use_scripts=False)
        end = time.perf_counter()
        check(values() == ([70] if watch else [1.375, 0.6875]), "Revision lost")
        trials.append(dict(open=opened-t, edit=revised-start, save=saved-revised, reopen=end-saved))
    result = dict(version=bpy.app.version_string, project=name, values=values(), trials=trials,
                  limitations=["In-process .blend control from GLB. Startup and import excluded.",
                               "Area lights, studio environment and procedural patterns lost on export.",
                               "Lounge softbox recreated for the relative energy change. No appearance claim."])
    (folder / (name + ".json")).write_text(json.dumps(result, indent=2) + "\n")


directory = Path(sys.argv[sys.argv.index("--")+1]).resolve()
for project in ("CinematicWatchMacro", "MidCenturyLounge"):
    run(directory, project)
