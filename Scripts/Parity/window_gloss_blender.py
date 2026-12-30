"""Cycles CPU companion to SkyAimTests.windowRoom. Pass a new output directory after --."""
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import time

import bpy
import numpy as np


def material(name, gray, metallic, roughness, transmission=0):
    surface = bpy.data.materials.new(name)
    surface.use_nodes = True
    shader = surface.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = (gray, gray, gray, 1)
    shader.inputs["Metallic"].default_value = metallic
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Transmission Weight"].default_value = transmission
    shader.inputs["IOR"].default_value = 1.5
    return surface


def box(size, position, surface):
    bpy.ops.mesh.primitive_cube_add(size=1, location=position)
    obj = bpy.context.object
    obj.name = surface.name
    obj.dimensions = size
    obj.data.materials.append(surface)


def window_room():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 4
    scene.cycles.pixel_filter_type = "BOX"
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_depth = "32"
    scene.render.use_persistent_data = True

    world = bpy.data.worlds.new("Neutral sky")
    world.use_nodes = True
    background = world.node_tree.nodes["Background"]
    background.inputs["Color"].default_value = (.4, .4, .4, 1)
    background.inputs["Strength"].default_value = 1
    scene.world = world
    bpy.ops.object.camera_add(location=(0, 0, 1), rotation=(0, 0, 0))
    scene.camera = bpy.context.object
    scene.camera.data.type = "ORTHO"
    scene.camera.data.ortho_scale = .5

    metal = material("Metal", .45, 1, .65)
    black = material("Dark", 0, 0, 1)
    glass = material("Window", 1, 0, .02, 1)
    box((2, 2, .1), (0, 0, -.05), metal)
    for sign in (-1, 1):
        box((2, .1, 2), (0, 1.05 * sign, 1), black)
        box((.1, 2, 2), (1.05 * sign, 0, 1), black)
        box((.7, 2, .04), (.65 * sign, 0, 2.02), black)
        box((.6, .7, .04), (0, .65 * sign, 2.02), black)
    box((.6, .6, .01), (0, 0, 2.02), glass)
    return scene


def render(scene, root, label, side, samples, seed=0, capture=False):
    scene.render.resolution_x = scene.render.resolution_y = side
    scene.cycles.samples = samples
    scene.cycles.seed = seed
    started = time.perf_counter()
    bpy.ops.render.render()
    elapsed = time.perf_counter() - started
    # Keep disk IO and statistics outside the timed interval. Read scene-linear
    # float pixels without a display transform or an 8-bit round trip.
    path = root / (label + ".exr")
    bpy.data.images["Render Result"].save_render(str(path), scene=scene)
    image = bpy.data.images.load(str(path), check_existing=False)
    rgba = np.empty(side * side * 4, dtype=np.float32)
    image.pixels.foreach_get(rgba)
    bpy.data.images.remove(image)
    rgb = rgba.reshape(side, side, 4)[:, :, :3].astype(np.float64)
    if not np.isfinite(rgb).all() or rgb.mean() < .001:
        raise RuntimeError(f"Invalid window render: {label}")
    steps = np.diff(rgb.mean(axis=2), axis=1)
    row = dict(image=path.name, side=side, spp=samples, seed=seed, seconds=elapsed,
               mean=float(rgb.mean()), grain=float(np.sqrt(np.mean(steps ** 2) / 2)))
    print("GLOSS_WINDOW", json.dumps(row), flush=True)
    if capture:
        row.update(pixels=rgb.mean(axis=2).ravel().tolist(), glossy=scene.cycles.blur_glossy)
    return row


def paired(root, holdout=False):
    """Keep the historical box-filter benchmark separate from the calibrated camera comparison."""
    root.mkdir(parents=True)
    scene = window_room()
    sky = scene.world.node_tree.nodes["Background"].inputs["Color"]
    sky.default_value = (204 / 512,) * 3 + (1,)
    c = scene.cycles
    c.pixel_filter_type = "BLACKMAN_HARRIS"
    c.filter_width = 1.5
    report = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(), device=c.device,
                  sky=sky.default_value[0], side=48, maxBounces=c.max_bounces, filter=c.pixel_filter_type,
                  width=c.filter_width, denoise=c.use_denoising, adaptive=c.use_adaptive_sampling, rows=[])
    # Higher-sample, unfiltered reference. Keep every seed separate and
    # reserve 0–2 for the original paired comparisons.
    if holdout:
        settings, seeds = [(0, 8192)], range(100, 124)
    else:
        settings = [(g, s) for g in (1, 0) for s in (64, 768)]
        seeds = range(3)
    for glossy, spp in settings:
        c.blur_glossy = glossy
        for seed in seeds:
            label = f"glossy-{glossy}-{spp}-{seed}"
            report["rows"].append(render(scene, root, label, 48, spp, seed, capture=True))
    (root / "report.json").write_text(json.dumps(report, allow_nan=False) + "\n")


def benchmark(root):
    root.mkdir(parents=True)
    scene = window_room()
    cpu = platform.processor()
    if sys.platform == "darwin":
        brand = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True)
        if brand.returncode == 0:
            cpu = brand.stdout.strip()
    report = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                  device=scene.cycles.device, cpu=cpu, logicalCPUs=os.cpu_count(),
                  filter=scene.cycles.pixel_filter_type, denoise=False, maxBounces=4,
                  adaptive=False, persistentData=True, budgetSeconds=1.0)
    report["warmup"] = render(scene, root, "warmup", 48, 16)
    report["fixed"] = [render(scene, root, f"fixed-{i}", 48, 64, i) for i in range(3)]
    report["pilot"] = [render(scene, root, f"pilot-{s}", 256, s) for s in (8, 32)]
    # Fit a cost per sample plus a fixed frame cost. Refine at the estimate
    # before timing three fixed-count trials with independent seeds.
    a, b = [r["seconds"] for r in report["pilot"]]
    rate = max((b-a)/24, b/64)
    overhead = max(0, a-8*rate)
    estimate = min(4096, max(1, round((report["budgetSeconds"]-overhead)/rate)))
    count = estimate
    for index in range(3):
        trial = render(scene, root, f"pilot-refine-{index}", 256, count)
        report["pilot"].append(trial)
        factor = report["budgetSeconds"] / trial["seconds"]
        if .95 < factor < 1.05:
            break
        count = min(4096, max(1, round(count*factor)))
    report["timed"] = [render(scene, root, f"timed-{i}", 256, count, i) for i in range(3)]
    # Cycles defaults to broadening glossy paths after a rough bounce.
    # Keep that comparison, then isolate the bias with identical seeds.
    report["filterGlossy"] = scene.cycles.blur_glossy
    report["reference"] = [render(scene, root, f"reference-{i}", 48, 768, i) for i in range(3)]
    scene.cycles.blur_glossy = 0
    report["unfiltered"] = [render(scene, root, f"unfiltered-{i}", 48, 768, i) for i in range(3)]
    report["matched"] = [render(scene, root, f"matched-{i}", 48, 64, i) for i in range(3)]
    report["medians"] = {
        key: {name: statistics.median(row[name] for row in report[key])
              for name in ("seconds", "mean", "grain", "spp")} for key in ("fixed", "timed", "reference", "unfiltered", "matched")
    }
    (root / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print("GLOSS_MEDIANS", cpu, json.dumps(report["medians"]))


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--holdout", action="store_true", help="capture 24 new 8192-sample unfiltered frames")
    modes.add_argument("--paired", action="store_true", help="capture matched uniform-sky trials and filter controls")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    if args.paired or args.holdout:
        paired(args.output.absolute(), holdout=args.holdout)
    else:
        benchmark(args.output.absolute())
