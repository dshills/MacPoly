"""Blender -b --factory-startup -P Scripts/Parity/metal_sky.py
Reference for RoughReflectionTests.testDimAmbientDoesNotDimPolishedSkyReflections.
A uniform world isolates sky throughput from environment filtering and occlusion.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
from time import perf_counter
import bpy


def display(x):
    # Match MacPoly's filmic curve and sRGB encoding, bypassing Blender's view transform.
    y = min(1, x * (2.51 * x + .03) / (x * (2.43 * x + .59) + .14))
    return 255 * (12.92 * y if y <= .0031308 else 1.055 * y ** (1 / 2.4) - .055)


bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.samples = 512
scene.cycles.max_bounces = 4
scene.cycles.use_denoising = scene.cycles.use_adaptive_sampling = False
scene.render.resolution_x = scene.render.resolution_y = 128
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'OPEN_EXR'
scene.render.image_settings.color_depth = '32'
bpy.ops.object.camera_add(location=(0, 0, 9))
scene.camera = bpy.context.object
scene.camera.data.lens = 294
scene.camera.data.sensor_width = 36
scene.world = bpy.data.worlds.new("Even")
scene.world.use_nodes = True
sky = scene.world.node_tree.nodes.get("Background")
sky.inputs["Color"].default_value = (.5, .5, .5, 1)
bpy.ops.mesh.primitive_uv_sphere_add(segments=96, ring_count=48, radius=.45)
bpy.ops.object.shade_smooth()
metal = bpy.data.materials.new("Metal")
metal.use_nodes = True
bpy.context.object.data.materials.append(metal)
bsdf = metal.node_tree.nodes.get("Principled BSDF")
bsdf.inputs["Base Color"].default_value = (.6, .6, .6, 1)
bsdf.inputs["Metallic"].default_value = 1
with TemporaryDirectory() as folder:
    for roughness, strength in [(.2, 1), (.2, .55), (.8, .55), (.2, 1.4)]:
        sky.inputs["Strength"].default_value = strength
        bsdf.inputs["Roughness"].default_value = roughness
        scene.render.filepath = str(Path(folder) / f"sky-{roughness}-{strength}.exr")
        start = perf_counter()
        bpy.ops.render.render(write_still=True)
        elapsed = perf_counter() - start
        pixels = bpy.data.images.load(scene.render.filepath).pixels[:]
        center = [display(pixels[4 * (y * 128 + x)]) for y in range(61, 67) for x in range(61, 67)]
        print(f"CYCLES rough={roughness} strength={strength} center={sum(center)/36:.3f} seconds={elapsed:.3f}")
