"""Run inside factory-startup Blender, once for each backend, with a new output directory."""
import json
from pathlib import Path
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
from window_gloss_blender import window_room, render  # noqa: E402


def run(out, backend, high):
    out.mkdir(parents=True, exist_ok=False)
    scene = window_room()
    prefs = bpy.context.preferences.addons["cycles"].preferences
    if backend not in ("CPU", "METAL"):
        raise ValueError("Use CPU or METAL")
    if backend == "METAL":
        prefs.compute_device_type = backend
    prefs.refresh_devices()
    selected = [dev for dev in prefs.devices if dev.type == backend]
    if len(selected) != 1:
        raise RuntimeError(f"Expected exactly one {backend} device")
    for dev in prefs.devices:
        dev.use = dev.type == backend
    c = scene.cycles
    c.device = "GPU" if backend == "METAL" else "CPU"
    c.pixel_filter_type = "BLACKMAN_HARRIS"
    c.filter_width = 1.5
    c.blur_glossy = 0
    sky = scene.world.node_tree.nodes["Background"].inputs["Color"]
    sky.default_value = (204 / 512,) * 3 + (1,)
    report = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(), backend=backend,
                  device=c.device, selected=selected[0].name, sky=sky.default_value[0], side=48,
                  maxBounces=c.max_bounces, filter=c.pixel_filter_type, width=c.filter_width,
                  denoise=c.use_denoising, adaptive=c.use_adaptive_sampling,
                  persistent=scene.render.use_persistent_data, rows=[])
    print("QUALITY_DEVICE", report, flush=True)
    report["warmup"] = render(scene, out, "warmup", 48, 64, 90)
    counts = (8192, 16384, 32768, 65536) if high else (64, 128, 256, 512, 1024, 2048, 4096)
    for i in range(4):
        for count in (counts if i % 2 == 0 else counts[::-1]):
            seed = 40 + i
            row = render(scene, out, f"quality-{count}-{seed}", 48, count, seed, capture=True)
            report["rows"].append(row)
    (out / "report.json").write_text(json.dumps(report, allow_nan=False) + "\n")


if __name__ == "__main__":
    dest, mode, *extra = sys.argv[sys.argv.index("--") + 1:]
    if extra not in ([], ["--high"]):
        raise ValueError("Expected [--high]")
    run(Path(dest).resolve(), mode, bool(extra))
