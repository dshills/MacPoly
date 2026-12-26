"""Independent W07 studio reconstruction for Blender background mode."""
import json
from pathlib import Path
import sys
import time

import bpy
from mathutils import Matrix, Vector


def frame(entry):
    direction = Vector(entry["forward"]).normalized()
    right = direction.cross(Vector(entry["up"])).normalized()
    up = right.cross(direction)
    mat = Matrix((right, up, -direction)).transposed().to_4x4()
    mat.translation = Vector(entry["at"])
    return mat


def main():
    folder, engine, count, seed, *fixture = sys.argv[sys.argv.index("--") + 1:]
    folder = Path(folder).resolve()
    scene_path = Path(fixture[0]) if fixture else folder / "Solstice.json"
    scene_data = json.loads(scene_path.read_text())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = {"cycles": "CYCLES", "eevee": "BLENDER_EEVEE"}[engine]
    scene.render.resolution_x, scene.render.resolution_y = 800, 560
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    world = scene.world = bpy.data.worlds.new("Unlit sky")
    world.color = (0, 0, 0)
    # New worlds in Blender 5.3 also have an active grey Background node.
    # world.color alone leaves a 0.05 RGB light in an otherwise black studio.
    for node in world.node_tree.nodes:
        if node.type == "BACKGROUND":
            node.inputs["Strength"].default_value = 0
    scene.view_settings.view_transform = "AgX"
    scene.display_settings.display_device = "sRGB"
    scene.view_settings.exposure = 0
    devices = []
    if engine == "cycles":
        pref = bpy.context.preferences.addons["cycles"].preferences
        pref.compute_device_type = "METAL"
        pref.refresh_devices()
        for d in pref.devices:
            d.use = d.type == "METAL"
            if d.use:
                devices.append(d.name)
        if not devices:
            raise RuntimeError("A Cycles Metal device is required for this comparison")
        scene.cycles.device = "GPU"
        scene.cycles.samples = int(count)
        scene.cycles.use_adaptive_sampling = False
        scene.cycles.use_denoising = False
        scene.cycles.max_bounces = 8
        scene.cycles.diffuse_bounces = 8
        scene.cycles.glossy_bounces = 8
        scene.cycles.transmission_bounces = 8
        scene.cycles.seed = int(seed)
    elif hasattr(scene, "eevee") and hasattr(scene.eevee, "taa_render_samples"):
        scene.eevee.taa_render_samples = int(count)
    camera = bpy.data.cameras.new("Studio")
    camera.sensor_fit = "HORIZONTAL"
    camera.sensor_width = 36
    camera.lens = scene_data["focal"]
    cam = bpy.data.objects.new("Studio", camera)
    cam.matrix_world = frame(scene_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    for source in scene_data["lights"]:
        light = bpy.data.lights.new(source["name"], "AREA")
        light.shape = "RECTANGLE"
        light.size, light.size_y = source["width"], source["height"]
        light.color = source["color"]
        light.energy = source["watts"]
        ob = bpy.data.objects.new(source["name"], light)
        ob.matrix_world = frame(source)
        scene.collection.objects.link(ob)
    materials = {}
    triangles = 0
    for item in scene_data["objects"]:
        name = item["material"]
        if name not in materials:
            mat = bpy.data.materials.new(name)
            mat.use_nodes = True
            inputs = mat.node_tree.nodes.get("Principled BSDF").inputs
            inputs["Base Color"].default_value = (*item["color"], 1)
            for slot, field in [("Metallic", "metal"), ("Roughness", "rough"), ("IOR", "ior"),
                                ("Transmission Weight", "glass")]:
                inputs[slot].default_value = item[field]
            materials[name] = mat
        mesh = bpy.data.meshes.new(item["name"])
        ind = item["indices"]
        mesh.from_pydata(item["points"], [], [ind[i:i+3] for i in range(0, len(ind), 3)], shade_flat=False)
        mesh.normals_split_custom_set_from_vertices(item["normals"])
        mesh.materials.append(materials[name])
        ob = bpy.data.objects.new(item["name"], mesh)
        scene.collection.objects.link(ob)
        triangles += len(mesh.polygons)
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.color_depth = "32"
    scene.render.image_settings.exr_codec = "ZIP"
    stem = folder / f"{engine}-{count}-{seed}"
    scene.render.filepath = str(stem.with_suffix(".exr"))
    start = time.perf_counter()
    bpy.ops.render.render(write_still=True)
    elapsed = time.perf_counter() - start
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    bpy.data.images["Render Result"].save_render(str(stem.with_suffix(".png")), scene=scene)
    summary = dict(fixture=scene_path.name, device=devices, version=bpy.app.version_string, engine=engine, width=800, height=560,
                   triangles=triangles, samples=int(count), seed=int(seed), seconds=elapsed)
    stem.with_suffix(".json").write_text(json.dumps(summary, indent=2))
    print(summary)


if __name__ == "__main__":
    main()
