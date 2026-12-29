"""Restore one editable tree mesh in the measured Autumn Island Blender delivery."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from challenge_forest_growth import schedule
from fixtures import digest, write_json
from production_frames import require


def run(source, out, blender):
    require(source not in out.parents, "Choose an output directory outside the growth delivery")
    receipt = json.loads((source / "report.json").read_text())
    samples = json.loads((source / "samples.json").read_text())
    final = json.loads((source / "final.json").read_text())
    timeline = schedule(samples, dict.fromkeys(samples[0]["ids"]), final)
    require(timeline == json.loads((source / "births.json").read_text()), "Wrong growth schedule")
    original = source / "Autumn-growth.blend"
    require(digest(original) == receipt["blendSHA256"], "Unexpected Blender source")
    out.mkdir(parents=True)
    config = out / "config"
    config.mkdir()
    project = out / "Autumn-crowns.blend"
    driver = Path(__file__).with_name("challenge_forest_edit_blender.py")
    timings = {}
    for mode in ("edit", "check"):
        start = time.perf_counter()
        with (out / (mode + ".log")).open("x") as log:
            subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode",
                            "--disable-autoexec", "--python-exit-code", "1", "--python", driver,
                            "--", mode, source, out], env=dict(os.environ, BLENDER_USER_CONFIG=str(config)),
                           stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
        timings[mode] = time.perf_counter() - start
        if mode == "edit":
            saved = digest(project)
    require(digest(original) == receipt["blendSHA256"] and digest(project) == saved, "Project changed")
    report = json.loads((out / "verified.json").read_text())
    require(report["detachedRejected"] and report["tintSwapRejected"] and
            report["seeks"] == 2 * len(samples), "Incomplete verification")
    report.update(seconds=timings, blendSHA256=saved, sourceSHA256=receipt["blendSHA256"],
                  bytes=project.stat().st_size, counts=timeline["counts"])
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Growth delivery from challenge_forest_growth.py")
    parser.add_argument("out", type=Path, help="New output directory")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.source.resolve(), args.out.resolve(), args.blender)
