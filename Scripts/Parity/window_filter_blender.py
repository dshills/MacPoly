"""Run in background Blender. Compare the same window with and without its pane."""
from pathlib import Path
import json
import sys

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
from window_gloss_blender import render, window_room


def run(out):
    out.mkdir(parents=True, exist_ok=False)
    scene = window_room()
    c = scene.cycles
    sky = scene.world.node_tree.nodes["Background"].inputs["Color"]
    sky.default_value = (204 / 512,) * 3 + (1,)
    c.pixel_filter_type = "BLACKMAN_HARRIS"
    c.filter_width = 1.5
    pane = scene.objects["Window"]
    result = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                  sky=sky.default_value[0], glossyDefault=c.blur_glossy,
                  device=c.device, filter=c.pixel_filter_type, filterWidth=c.filter_width,
                  maxBounces=c.max_bounces, adaptive=c.use_adaptive_sampling,
                  denoise=c.use_denoising, rows=[])
    for seed in range(200, 204):
        for glass in (True, False):
            pane.hide_render = not glass
            for strength in (0, 0.5, 1):
                c.blur_glossy = strength
                label = f"{'glass' if glass else 'open'}-{strength}-{seed}"
                row = render(scene, out, label, 48, 2048, seed)
                row.update(glass=glass, glossy=c.blur_glossy)
                result["rows"].append(row)
    (out / "filter.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")


if __name__ == "__main__":
    run(Path(sys.argv[sys.argv.index("--") + 1]).resolve())
