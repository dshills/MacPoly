#!/usr/bin/env python3
"""Render matched Orbit before and after with the same camera, AA and resolution.

Usage: compare.py <macpoly> <folder-containing-Walk.mp4-and-Orbit.macpoly> <output> [plain|caught|both]
"""
from pathlib import Path
import argparse
import os
import sys
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("macpoly", type=Path)
parser.add_argument("scene", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("mode", nargs="?", choices=["plain", "caught", "both"], default="both")
parser.add_argument("--width", type=int, default=960, help="16:9 frame width")
parser.add_argument("--runs", type=int, default=1)
options = parser.parse_args()
os.environ["MACPOLY_BIN"] = str(options.macpoly.resolve())
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
from core import Scene

out, folder = options.output.resolve(), options.scene.resolve()
out.mkdir(parents=True, exist_ok=True)
document, plate = next(folder.glob("Orbit*.macpoly")), folder / "Walk.mp4"
movie = dict(backgroundVideo=str(plate), width=options.width, height=options.width*9//16,
             shadingMode="materialPreview", samples=4, startFrame=0, endFrame=47, overwrite=True)
# The small foreground block, in pixels from the top left of the original 480 × 270 clip.
keys = [
    (0, [223,151,267,150,274,158,274,189,231,192,225,182]),
    (24,[208,154,251,155,257,161,257,195,209,195,208,187]),
    (47,[191,151,245,156,244,164,237,196,190,191,190,180]),
]
details = dict(shadowCatcher=True, shadowDirection=[0.95, -1, -0.55], shadowStrength=0.68,
               foregroundMask=[dict(frame=f, vertices=p, feather=0.65) for f,p in keys])
# Position the sculpture behind the small foreground block in both runs.
# Apply the moves in memory, leaving the original file unchanged.
moves = [("object_transform", dict(object=name, translation=[0.39, 0, -0.62], relative=True))
         for name in ("Plinth", "Edge", "Sun", "Ring", "Orbit")]
render = Scene("Video integration")
for i in range(options.runs):
    for mode, extra in [("plain", {}), ("caught", details)]:
        if options.mode not in (mode, "both"):
            continue
        path = out / (mode + ".mp4")
        begin = time.monotonic()
        reply = render._run([("scene_open", {"path": str(document)}), *moves, ("scene_validate", {}),
                             ("render_movie", dict(movie, outputPath=str(path), **extra))], 600)
        elapsed = time.monotonic() - begin
        assert reply[-1]["frameCount"] == 48
        print(f"{mode} run {i+1} {elapsed:.3f}s, {48/elapsed:.2f} frames/s, {path}", flush=True)
