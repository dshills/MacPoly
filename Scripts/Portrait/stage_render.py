"""Render both static Portrait Studio rigs serially, retaining the camera's own focus."""
import argparse
import json
from pathlib import Path
import shutil

from render import render


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenes", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--width", type=int, default=240)
    parser.add_argument("--samples", type=int, default=24)
    parser.add_argument("--views", nargs="+", default=["front", "threeQuarter", "profile"],
                        choices=["front", "threeQuarter", "profile"])
    parser.add_argument("--lights", nargs="+", default=["Neutral", "Rim"], choices=["Neutral", "Rim"])
    args = parser.parse_args()
    args.output.mkdir()
    for filename in ["CREDIT.md", "Infinite-Scan_License.txt"]:
        shutil.copy2(args.scenes / filename, args.output)
    data = {"runtime": args.revision, "shots": []}
    for view in args.views:
        for name in ["Lee", "Mira"]:
            for light in args.lights:
                label = f"{name}-{view}-{light}"
                record = render(args.cli, args.scenes, args.output, label, "Portrait Camera",
                                args.width, args.samples, label, bounces=6, denoise=True, camera_focus=True)
                print(label, round(record["seconds"], 2), record["peakRSSBytes"], flush=True)
                data["shots"].append(record)
                (args.output / "report.json").write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    main()
