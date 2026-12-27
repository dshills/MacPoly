"""Render the native study with a single MacPoly CLI process at a time (macOS)."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess


def render(cli, source, output, variant, camera, width, spp, label, *, height=None, bounces=4, denoise=False, camera_focus=False):
    if height is None:
        height = width * 5 // 4
    dest = output / (label + ".png")
    command = [str(cli), "render", str(source / (variant + ".macpoly")), "--camera", camera,
               "--engine", "pathtracer", "--frame", "1", "--width", str(width),
               "--height", str(height), "--spp", str(spp), "--bounces", str(bounces),
               "--shutter", "0", *([] if camera_focus else ["--dof-fstop", "0"]), "--no-glow", *([] if denoise else ["--no-denoise"]),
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
            or result["width"] != width or result["height"] != height
            or not dest.is_file()):
        raise RuntimeError(report)
    peak = re.search(r"(\d+)\s+maximum resident set size", usage.read_text())
    if not peak:
        raise RuntimeError("Expected macOS time -l memory report")
    return dict(name=label, variant=variant, camera=camera, width=width,
                height=height, samples=spp, bounces=bounces, denoise=denoise, seconds=result["elapsedSeconds"],
                peakRSSBytes=int(peak[1]), sha256=report["outputs"][0]["sha256"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("study", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--runtime-revision", required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--mira", action="store_true", help="Render the separate Mira study")
    mode.add_argument("--eyes", action="store_true", help="Compare eye variants from study.sh eyes")
    mode.add_argument("--skin", action="store_true", help="Compare skin variants from study.sh skin")
    args = parser.parse_args()
    cli = Path(os.environ["PRODUCTS"]) / "macpoly"
    output = args.output
    required = "Skin.macpoly" if args.skin else "Head-4096.macpoly"
    if args.eyes:
        required = "Optical.macpoly"
    elif args.mira:
        required = "Mira.macpoly"
    if not (args.study / required).is_dir():
        parser.error("The render suite requires the real scan study")
    output.mkdir()
    for name in ("CREDIT.md", "Infinite-Scan_License.txt"):
        shutil.copyfile(args.study / name, output / name)
    version = subprocess.check_output([str(cli), "--version"], text=True).strip()
    chip = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    data = dict(chip=chip, runtime=version, runtimeRevision=args.runtime_revision,
                generatorRevision=subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
                renders=[], medians={})

    def shot(*params, **options):
        row = render(cli, args.study, output, *params, **options)
        data["renders"].append(row)
        print(row["name"], round(row["seconds"], 3), "s", row["peakRSSBytes"], "bytes RSS", flush=True)

    if args.mira:
        for camera in ("Front", "ThreeQuarter", "Profile"):
            shot("Mira", camera, 240, 32, camera, denoise=True)
        for variant in ("Mira", "Scripted"):
            shot(variant, "Eyes", 480, 64, variant, height=195, bounces=8, denoise=True)
        (output / "measurements.json").write_text(json.dumps(data, indent=2) + "\n")
        return

    if args.eyes:
        for camera in ("Front", "ThreeQuarter", "Profile"):
            for variant in ("Closed", "Optical"):
                shot(variant, camera, 240, 32, camera + variant, denoise=True)
        for variant in ("Closed", "Base", "Optical", "Softbox", "Look", "Scripted"):
            shot(variant, "Eyes", 480, 64, variant, height=195, bounces=8, denoise=True)
        for depth in (4, 8):
            shot("Optical", "Grazing", 480, 64, "Grazing" + str(depth),
                 height=195, bounces=depth, denoise=True)
        (output / "measurements.json").write_text(json.dumps(data, indent=2) + "\n")
        return

    if args.skin:
        # Center view and zero control first. Keep any failing render report.
        for variant in ("Plain", "Zero", "Legacy", "Skin", "RimPlain", "RimSkin", "RimLegacy"):
            shot(variant, "ThreeQuarter", 480, 96, variant)
            if variant == "Zero" and data["renders"][0]["sha256"] != data["renders"][1]["sha256"]:
                raise RuntimeError("Zero strength changed the reference image")
        for camera in ("Front", "Profile"):
            for variant in ("Plain", "Legacy", "Skin"):
                shot(variant, camera, 480, 96, camera + variant)
        for preset in ("skin-light", "skin-tan", "skin-dark"):
            for variant in (preset, preset + "-profile"):
                shot(variant, "ThreeQuarter", 480, 96, variant)
        (output / "measurements.json").write_text(json.dumps(data, indent=2) + "\n")
        shutil.copyfile(Path(__file__).with_name("SkinReview.html"), output / "Review.html")
        return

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
