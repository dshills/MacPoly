"""CPU-only author and independent radiometric checks for challenge_car_lights.py."""
import json
import math
from pathlib import Path
import sys

import bpy
from mathutils import Matrix, Quaternion


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def cpu(scene):
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.denoising_use_gpu = False


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    cpu(scene)
    scene.render.fps = 24
    scene.frame_start, scene.frame_end = 0, 24
    check(bpy.ops.import_scene.gltf(filepath=str(glb)) == {"FINISHED"}, "Cannot open the baked car")
    check(not any(o.type == "LIGHT" for o in scene.objects), "Unexpected lights in GLB")
    scene.camera = scene.objects["HypercarHeroCam"]
    scene.frame_set(0)
    render = json.loads(source.with_name("render.json").read_text())
    scene.render.resolution_x, scene.render.resolution_y = render["width"], render["height"]
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.exposure = environment["exposureStops"]
    world = scene.world = bpy.data.worlds.new("Studio")
    tree = world.node_tree
    tree.nodes.clear()
    path = tree.nodes.new("ShaderNodeLightPath")
    mix = tree.nodes.new("ShaderNodeMixShader")
    tree.links.new(path.outputs["Is Camera Ray"], mix.inputs[0])
    for index, strength in enumerate((environment["ambientIntensity"], 1.0), 1):
        sky = tree.nodes.new("ShaderNodeBackground")
        sky.inputs["Color"].default_value = (*environment["backgroundColor"], 1)
        sky.inputs["Strength"].default_value = strength
        tree.links.new(sky.outputs[0], mix.inputs[index])
        sky.location = (-310, -170 * index)
    path.location = (-620, 100)
    output = tree.nodes.new("ShaderNodeOutputWorld")
    output.location = (250, 0)
    tree.links.new(mix.outputs[0], output.inputs["Surface"])

    axis = Matrix.Rotation(math.pi / 2, 4, "X")
    for name, obj in panels.items():
        data, transform = obj["light"], obj["transform"]
        check(data["lightType"] == "area" and obj["parentID"] is None and transform["scale"] == [1, 1, 1]
              and obj["renderEnabled"] and data.get("range") is None, f"Unsupported panel {name}")
        lamp = bpy.data.lights.new(name, "AREA")
        lamp.shape = "RECTANGLE"
        lamp.size, lamp.size_y = data["areaWidth"], data["areaHeight"]
        lamp.use_shadow = data["castsShadow"]
        lamp.normalize = True
        lamp.color = data["color"]
        # CPUPathTracer.LampSample in the package's default uncalibrated mode
        # uses radiance per unit area. Blender normalizes rectangular emitters.
        lamp.energy = math.pi * data["areaWidth"] * data["areaHeight"] * data["intensity"]
        item = bpy.data.objects.new(name, lamp)
        scene.collection.objects.link(item)
        x, y, z, w = transform["rotation"]
        item.matrix_world = axis @ Matrix.Translation(transform["translation"]) @ Quaternion((w, x, y, z)).to_matrix().to_4x4()
    bpy.ops.file.pack_all()
    check(bpy.ops.wm.save_as_mainfile(filepath=str(target)) == {"FINISHED"}, "Cannot save lighting")


def placement_error(obj, transform):
    # Expanded native quaternion basis, independent of the Blender conversion.
    x, y, z, w = transform["rotation"]
    columns = [(1-2*(y*y+z*z), 2*(x*y+z*w), 2*(x*z-y*w)),
               (2*(x*y-z*w), 1-2*(x*x+z*z), 2*(y*z+x*w)),
               (2*(x*z+y*w), 2*(y*z-x*w), 1-2*(x*x+y*y)), transform["translation"]]
    return max(math.dist((c.x, c.z, -c.y), v) for c, v in zip(obj.matrix_world.col, columns))


def expected_light(data, distance):
    # Projected solid angle of a centered parallel rectangle at a white diffuse receiver.
    x, y = data["areaWidth"] / (2*distance), data["areaHeight"] / (2*distance)
    a, b = math.hypot(1, x), math.hypot(1, y)
    omega = 2 * (x/a * math.atan(y/a) + y/b * math.atan(x/b))
    return [c * data["intensity"] * omega / math.pi for c in data["color"]]


def measure(scene, label):
    path = out / (label + ".exr")
    scene.render.filepath = str(path)
    check(bpy.ops.render.render(scene=scene.name, write_still=True) == {"FINISHED"}, f"Failed probe {label}")
    image = bpy.data.images.load(str(path))
    check(tuple(image.size) == (4, 4), "Unexpected probe dimensions")
    pixels = image.pixels[:]
    return [math.fsum(pixels[i::4])/16 for i in range(3)]


def relative(actual, expected):
    check(all(math.isfinite(value) for value in actual), "Non-finite probe")
    return max(abs(a/e - 1) for a, e in zip(actual, expected))


def probe_scene():
    probe = bpy.data.scenes.new("Reference")
    cpu(probe)
    probe.render.resolution_x = probe.render.resolution_y = 4
    probe.render.resolution_percentage = 100
    probe.cycles.samples = 1024
    probe.cycles.use_denoising = probe.cycles.use_adaptive_sampling = False
    probe.cycles.max_bounces = 1
    probe.render.image_settings.file_format = "OPEN_EXR"
    probe.render.image_settings.color_depth = "32"
    cam = bpy.data.objects.new("Probe", bpy.data.cameras.new("Probe"))
    probe.collection.objects.link(cam)
    probe.camera = cam
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = 0.0001
    cam.location = (0, 0, 1)
    plane = bpy.data.meshes.new("Receiver")
    plane.from_pydata([(-1,-1,0), (1,-1,0), (1,1,0), (-1,1,0)], [], [(0,1,2,3)])
    card = bpy.data.objects.new("Receiver", plane)
    material = bpy.data.materials.new("White")
    plane.materials.append(material)
    nodes = material.node_tree
    nodes.nodes.clear()
    output = nodes.nodes.new("ShaderNodeOutputMaterial")
    diffuse = nodes.nodes.new("ShaderNodeBsdfDiffuse")
    mirror = nodes.nodes.new("ShaderNodeBsdfAnisotropic")
    for shader in (diffuse, mirror):
        shader.inputs["Color"].default_value = (1, 1, 1, 1)
        shader.inputs["Roughness"].default_value = 0
    nodes.links.new(mirror.outputs[0], output.inputs["Surface"])
    return probe, card, diffuse, output


def preview(scene):
    # In-memory preview overrides leave the full-resolution project untouched.
    scene.frame_set(0)
    scene.cycles.samples = 24
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = True
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.render.resolution_x, scene.render.resolution_y = 640, 360
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(out / "Preview.png")
    check(bpy.ops.render.render(scene=scene.name, write_still=True) == {"FINISHED"}, "Preview failed")


def verify():
    bpy.ops.wm.open_mainfile(filepath=str(target), load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    check(scene.cycles.device == "CPU" and not scene.cycles.denoising_use_gpu, "Wrong render device")
    camera_obj = next(obj for obj in package["objects"] if obj["id"] == package["activeCameraID"])
    check(scene.camera.name == camera_obj["name"] and placement_error(scene.camera, camera_obj["transform"]) < 1e-5,
          "Camera pose changed")
    half_width = camera_obj["camera"]["sensorWidthMM"] / (2 * camera_obj["camera"]["focalLengthMM"])
    corner = scene.camera.data.view_frame(scene=scene)[0]
    check(math.dist((corner.x/-corner.z, corner.y/-corner.z), (half_width, half_width*9/16)) < 1e-5,
          "Camera framing changed")
    check(sum(o.type == "MESH" for o in scene.objects) == 39, "Mesh inventory changed")
    check({o.name for o in scene.objects if o.type == "LIGHT"} == panels.keys(), "Light inventory changed")
    check(len([i for i in bpy.data.images if i.packed_file]) == 8, "Expected eight packed textures")
    check(scene.render.fps == 24 and (scene.frame_start, scene.frame_end) == (0, 24), "Timeline changed")
    for name in ("Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"):
        scene.frame_set(0)
        start = scene.objects[name].matrix_world.copy()
        scene.frame_set(6)
        angle = start.to_quaternion().rotation_difference(scene.objects[name].matrix_world.to_quaternion()).angle
        check(abs(math.cos(angle)) < 1e-5, f"Quarter turn missing on {name}")

    preview(scene)
    probe, card, diffuse, output = probe_scene()
    probe.world = scene.world
    camera = measure(probe, "Camera")
    probe.collection.objects.link(card)
    reflected = measure(probe, "Mirror")
    rgb = environment["backgroundColor"]
    check(relative(camera, rgb) < 0.001, "Wrong camera background")
    check(relative(reflected, [x*environment["ambientIntensity"] for x in rgb]) < 0.001, "Wrong reflected sky")
    result = dict(blender=bpy.app.version_string, camera=camera, mirror=reflected, lights={})
    probe.world = None
    output.id_data.links.new(diffuse.outputs[0], output.inputs["Surface"])
    distance = 5.0
    for name, source_obj in panels.items():
        obj, data = scene.objects[name], source_obj["light"]
        lamp = obj.data
        error = placement_error(obj, source_obj["transform"])
        check(error < 1e-5 and lamp.shape == "RECTANGLE" and lamp.normalize and lamp.use_shadow, f"Bad panel {name}")
        check(math.dist(lamp.color, data["color"]) < 1e-5 and
              math.dist((lamp.size, lamp.size_y), (data["areaWidth"], data["areaHeight"])) < 1e-5, f"Bad shape {name}")
        # Test a copy isolated from all other lights, geometry and sky, in panel-local space.
        panel = bpy.data.objects.new("Test panel", lamp.copy())
        panel.location = (0, 0, distance)
        probe.collection.objects.link(panel)
        predicted = expected_light(data, distance)
        measured = measure(probe, name)
        delta = relative(measured, predicted)
        check(delta < 0.005, f"Radiometry error {delta} for {name}")
        result["lights"][name] = dict(watts=lamp.energy, transformError=error, expected=predicted,
                                      measured=measured, relativeError=delta)
        if name == "OverheadKeyRibbon":
            panel.data.energy = data["intensity"]
            wrong = relative(measure(probe, "RawIntensity"), predicted)
            check(wrong > 0.9, "Raw-intensity negative control did not fail")
            result["rawIntensityError"] = wrong
        probe.collection.objects.unlink(panel)
    (out / "measurements.json").write_text(json.dumps(result, indent=2, allow_nan=False))


stage, source, glb, out = sys.argv[-4:]
source, glb, out = map(Path, (source, glb, out))
target = out / "Roll.blend"
package = json.loads(source.read_text())
panels = {o["name"]: o for o in package["objects"] if o["kind"] == "light"}
environment = package["environment"]
check(len(panels) == 5 and not package.get("calibratedLighting"), "Expected five uncalibrated panels")
check(environment["preset"] == "studio" and not environment.get("hdriImageID") and not environment.get("sunSky"),
      "Expected a uniform studio environment")
{"build": build, "verify": verify}[stage]()
