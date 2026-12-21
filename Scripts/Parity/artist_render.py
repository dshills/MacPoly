"""Render and check the fixed Solstice exposure. Use Blender's Python."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

import OpenEXR

from studio_report import verify_reference
from verify import file_hash, require

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
STUDIO = ROOT / "docs/milestones/P10-Solstice.macpoly"


def checks(metrics):
    regions = metrics["regionRMSE"]
    require(set(regions) == {"glass", "shadow", "cap"}, "Missing or changed masks")
    return {
        "relativeRMSE": 0 <= metrics["relativeRMSE"] <= .03,
        "displaySSIM": .98 <= metrics["displaySSIM"] <= 1,
        "opaqueSilhouette": metrics["silhouetteDisagreement"] == metrics["alphaMax"] == 0,
        **{name: 0 <= error <= .05 for name, error in regions.items()},
    }


def run(cli, folder, output, spp=256):
    baseline = json.loads((ROOT / "docs/milestones/Calibrated.json").read_bytes())
    reference, identity = verify_reference(folder, 32)
    require(identity["images"] == baseline["reference"]["images"], "Reference image changed")
    output.mkdir(parents=True, exist_ok=False)
    executable = file_hash(cli)
    report = dict(scope="Single Solstice image per engine, no timing or release qualification",
                  cliSHA256=executable, documentHash=baseline["documentHash"],
                  referenceSHA256=file_hash(reference),
                  comparatorSHA256=file_hash(HERE / "studio_compare.py"), engines={})
    for engine in ("metal", "cpu"):
        image = output / f"{engine}.exr"
        options = ["--engine", engine, "--width", "800", "--height", "560", "--tile-size", "128",
                   "--spp", str(spp), "--sample-start", "0", "--bounces", "8", "--clamp-indirect", "10",
                   "--no-denoise", "--passes"]
        with image.with_suffix(".json").open("xb") as out:
            subprocess.run([cli, "render-tiles", STUDIO, *options, "--output", image, "--json"],
                           stdout=out, check=True)
        receipt = json.loads(image.with_suffix(".json").read_bytes())
        result = receipt["result"]
        require(receipt["documentHash"] == report["documentHash"] and receipt["status"] == "ok"
                and file_hash(cli) == executable and receipt["outputs"][0]["bytes"] == image.stat().st_size
                and Path(receipt["outputs"][0]["path"]).resolve() == image.resolve()
                and (result["width"], result["height"], result["sampleStart"]) == (800, 560, 0)
                and result["engine"] == engine and result["samplesPerPixel"] == spp
                and result["indirectClamp"] == 10, "Mismatched renderer or settings")
        channels = OpenEXR.File(str(image), separate_channels=True).channels()
        require(all(f"ViewLayer.{layer}.{ch}" in channels
                    for layer in ("Combined", "Direct", "Indirect", "Emission") for ch in "RGB"),
                "Missing beauty or transport passes")
        del channels
        metrics = json.loads(subprocess.check_output([sys.executable, HERE / "studio_compare.py", reference, image]))
        row = dict(options=options, sha256=file_hash(image), metrics=metrics, checks=checks(metrics))
        report["engines"][engine] = row
        print(engine, metrics["relativeRMSE"], metrics["regionRMSE"], flush=True)
    report["passed"] = all(all(row["checks"].values()) for row in report["engines"].values())
    (output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    return report["passed"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--spp", type=int, choices=[256, 512, 1024, 2048, 4096], default=256)
    args = parser.parse_args()
    sys.exit(0 if run(args.cli.resolve(), args.reference, args.output, args.spp) else 1)
