"""Render the native study with a single MacPoly CLI process at a time (macOS)."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess


def render(cli, source, output, variant, camera, width, spp, label):
    dest = output / (label + ".png")
    command = [str(cli), "render", str(source / (variant + ".macpoly")), "--camera", camera,
               "--engine", "pathtracer", "--frame", "1", "--width", str(width),
               "--height", str(width * 5 // 4), "--spp", str(spp), "--bounces", "4",
               "--shutter", "0", "--dof-fstop", "0", "--no-glow", "--no-denoise",
               "--output", str(dest), "--json"]
    usage = output / (label + ".time")
    run = subprocess.run(["/usr/bin/time", "-l", "-o", str(usage), *command],
                         stdout=subprocess.PIPE, text=True)
    (output / (label + ".json")).write_text(run.stdout)
    run.check_returncode()
    report = json.loads(run.stdout)
    result = report["result"]
    if (report["status"] != "ok" or report["warnings"] or result["engine"] != "pathtracer"
            or not result["usedHardwareRayTracing"] or result["cameraName"] != camera
            or result["samplesRendered"] != spp or result["framesRendered"] != 1
            or result["width"] != width or result["height"] != width * 5 // 4
            or not dest.is_file()):
        raise RuntimeError(report)
    peak = re.search(r"(\d+)\s+maximum resident set size", usage.read_text())
    if not peak:
        raise RuntimeError("Expected macOS time -l memory report")
    return dict(name=label, variant=variant, camera=camera, width=width,
                height=width * 5 // 4, samples=spp, seconds=result["elapsedSeconds"],
                peakRSSBytes=int(peak[1]), sha256=report["outputs"][0]["sha256"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("study", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--runtime-revision", required=True)
    args = parser.parse_args()
    cli = Path(os.environ["PRODUCTS"]) / "macpoly"
    output = args.output
    if not (args.study / "Head-4096.macpoly").is_dir():
        parser.error("The render suite requires the real scan study")
    output.mkdir()
    for name in ("CREDIT.md", "Infinite-Scan_License.txt"):
        shutil.copyfile(args.study / name, output / name)
    version = subprocess.check_output([str(cli), "--version"], text=True).strip()
    chip = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    data = dict(chip=chip, runtime=version, runtimeRevision=args.runtime_revision,
                generatorRevision=subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
                renders=[], medians={})

    def shot(*params):
        row = render(cli, args.study, output, *params)
        data["renders"].append(row)
        print(row["name"], round(row["seconds"], 3), "s", row["peakRSSBytes"], "bytes RSS", flush=True)

    for cam in ("Front", "ThreeQuarter", "Profile"):
        shot("Head-4096", cam, 640, 96, cam)
    for variant in ("Clay", "Checker", "Head-2048"):
        shot(variant, "ThreeQuarter", 640, 96, variant)
    # One warm-up and three interleaved process launches per texture size.
    for n in range(4):
        for variant in ("Head-2048", "Head-4096"):
            shot(variant, "ThreeQuarter", 400, 32, f"trial-{variant}-{n}")
    for variant in ("Head-2048", "Head-4096"):
        runs = [r for r in data["renders"] if r["variant"] == variant and r["width"] == 400][-3:]
        data["medians"][variant] = {key: statistics.median(r[key] for r in runs)
                                    for key in ("seconds", "peakRSSBytes")}
    (output / "report.json").write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    main()
