"""Third Q04 fixture. Sample just the center segment of a four-point Catmull-Rom path."""
from pathlib import Path
import tempfile

from fixtures import packages, recipes


def tower_position(frame):
    # Symmetry cancels the cubic terms for these four controls.
    u = frame / 48
    return [-1 + 2*u, 2, -2*u*(1-u)]


def make_follow_path(out):
    """Generate a synthetic scene alongside the immutable P00 native packages."""
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    destination = out / "FollowPath.macpoly"
    if destination.exists():
        raise FileExistsError(destination)
    cases = recipes()["cases"]
    cases["orbit"] = {
        "documentUUID": "031bda40-2530-5551-b8cf-cd92ec7c8a67",
        "object": "Tower",
        "constraint": {
            "kind": "followPath", "name": "Follow Path", "enabled": True, "influence": 1,
            "id": "61a32176-beec-556e-b7d2-e7119d1060c4", "cyclic": False,
            "speed": 1/6, "phase": 1/3, "alignToTangent": False,
            "controlPoints": [[-3, 2, 4], [-1, 2, 0], [1, 2, 0], [3, 2, 4]],
        },
    }
    with tempfile.TemporaryDirectory(dir=out) as work:
        packages(Path(work), cases)
        (Path(work) / "Orbit.macpoly").rename(destination)
    return destination


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    print(make_follow_path(parser.parse_args().output))
