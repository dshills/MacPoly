"""Compare observable socket contracts without assuming an identical random stream."""
import json
import math
from pathlib import Path
import sys


def check(path):
    data = json.loads(Path(path).read_text())
    expected = {"0": 1, "1": 13, "2": 49, "3": 49, "1,0": 13, "1,1": 49, "all": 49}
    if data["faces"] != expected:
        raise ValueError(f"Unexpected nested realization: {data['faces']}")
    samples = data["samples"]
    if len(samples["421/0.0"]) != 1800 or samples["421/0.35"] == samples["422/0.35"]:
        raise ValueError("Check the candidate count and seed response.")
    report = {"faces": data["faces"], "seeds": {}}
    if "build" in data:
        report.update(build=data["build"], version=data["version"])
    for seed in (421, 422):
        points = samples[f"{seed}/0.35"]
        if not 2 <= len(points) < 1800:
            raise ValueError("Expected a nonempty, thinned sample set.")
        if any(not (abs(x) <= 3.000001 and abs(y) <= 3.000001 and abs(z) < 1e-6) for x, y, z in points):
            raise ValueError("Point outside the emitter.")
        closest = min(math.dist(p, q) for i, p in enumerate(points) for q in points[:i])
        if closest < 0.35 - 1e-6:
            raise ValueError(f"Spacing violation: {closest}")
        report["seeds"][seed] = {"accepted": len(points), "closest": closest}
    return report


if __name__ == "__main__":
    print(json.dumps({"native": check(sys.argv[1]), "blender": check(sys.argv[2])}, indent=2))
