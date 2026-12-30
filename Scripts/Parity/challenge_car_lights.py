"""Restore the Hypercar lights and verify the saved delivery in a fresh Blender process."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from fixtures import ROOT, digest, write_json


def run(glb, out, blender):
    out.mkdir(parents=True, exist_ok=False)
    scene = ROOT / "Examples/HypercarStudioReveal.macpoly/scene.json"
    inputs = (glb, scene, scene.with_name("render.json"))
    hashes = [digest(path) for path in inputs]
    elapsed = {}
    for stage in ("build", "verify"):
        start = time.perf_counter()
        args = [blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
                "--python-exit-code", "1", "--python", Path(__file__).resolve().with_name("challenge_car_lights_blender.py"),
                "--", stage, scene, glb, out]
        with (out / (stage + ".log")).open("w") as log:
            subprocess.run(args, check=True, stdout=log, stderr=subprocess.STDOUT, timeout=180,
                           env=dict(os.environ, OMP_NUM_THREADS="2", OPENBLAS_NUM_THREADS="2"))
        elapsed[stage] = time.perf_counter() - start
    if hashes != [digest(path) for path in inputs]:
        raise ValueError("An input changed during delivery")
    report = json.loads((out / "measurements.json").read_text())
    report.update(seconds=elapsed, glbSHA256=hashes[0], sceneSHA256=hashes[1], renderSHA256=hashes[2],
                  blendSHA256=digest(out / "Roll.blend"))
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glb", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.glb.resolve(), args.out.resolve(), args.blender)
