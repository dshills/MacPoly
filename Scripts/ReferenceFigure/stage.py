"""Put an edited Alice Rig.macpoly in the garden without refitting the figure."""
import argparse
import json
import math
from pathlib import Path
import shutil

from fit import Scene, execute
import alice


def frame_shift(source):
    """Reproduce the portrait framing when the fit report is available."""
    report = source.parent/"Measurements.json"
    if not report.is_file():
        return 0
    offset = json.loads(report.read_text()).get("fit", {}).get("balance", 0)
    if not isinstance(offset, (int, float)) or not math.isfinite(offset) or abs(offset) > .1:
        raise ValueError("The portrait offset in Measurements.json is outside the fitted range.")
    return offset


def restage(scene, source, out, movie):
    if not source.is_dir() or source.suffix.lower() != ".macpoly":
        raise ValueError("Choose the editable Alice Rig.macpoly package.")
    if source in out.parents or source == out:
        raise ValueError("Choose a destination outside the source project.")
    shift = frame_shift(source)
    out.mkdir(parents=True, exist_ok=False)
    scene.tool("scene_open", path=str(source))
    alice.stage(scene, out, shift, movie)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--movie", action="store_true", help="Also render the walk and portrait loops.")
    args = parser.parse_args()
    out = args.output.resolve()
    scene = Scene("Alice")
    try:
        restage(scene, args.source.resolve(strict=True), out, args.movie)
        execute(scene, out)
    finally:
        shutil.rmtree(scene._temp, ignore_errors=True)


if __name__ == "__main__":
    main()
