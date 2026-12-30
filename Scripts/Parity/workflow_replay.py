"""Independently decode each native undo and redo. A mismatch keeps the run failed."""
import argparse
from pathlib import Path

from fixtures import ROOT, write_json
from production_frames import require
from workflow_shots import native, SHOTS


def verify(folder):
    reports = {}
    for path in sorted(folder.glob("*/native.json")):
        name = path.parent.name
        require(name in {*SHOTS, "Hypercar", "Autumn", "Mira"}, f"Unexpected shot {name}")
        report = native(name, ROOT / "Examples" / (name + ".macpoly"), path.parent)
        reports[name] = report
        print(name, "Pixel mismatches", report["pixelFailures"])
        if "burst" in report:
            print(name, "Burst mismatch", report["burst"].get("pixelFailure"))
    require(reports, "No completed panels")
    require({p.parent.name for p in folder.glob("*/open.png")} == set(reports), "Incomplete panel")
    write_json(folder / "replay.json", reports)
    require(all(not r["pixelFailures"] and "pixelFailure" not in r.get("burst", {}) for r in reports.values()), "Native replay differs from reference")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    verify(parser.parse_args().folder)
